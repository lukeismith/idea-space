package auth

import (
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rsa"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	AppleJWKSURL = "https://appleid.apple.com/auth/keys"
	AppleIssuer  = "https://appleid.apple.com"
)

const (
	// Apple rotates JWKS rarely; refresh daily, and refetch on an unknown kid
	// at most once a minute so a garbage token can't hammer Apple.
	jwksTTL             = 24 * time.Hour
	jwksRefetchInterval = time.Minute
)

var ErrUnknownKeyID = errors.New("auth: unknown JWKS key id")

type AppleVerifier struct {
	jwksURL  string
	issuer   string
	audience string
	client   *http.Client
	Now      func() time.Time

	mu        sync.Mutex
	keys      map[string]crypto.PublicKey
	fetchedAt time.Time
}

func NewAppleVerifier(jwksURL, issuer, audience string) *AppleVerifier {
	return &AppleVerifier{
		jwksURL:  jwksURL,
		issuer:   issuer,
		audience: audience,
		client:   &http.Client{Timeout: 10 * time.Second},
		Now:      time.Now,
		keys:     map[string]crypto.PublicKey{},
	}
}

// Verify checks an Apple identity token and returns its stable `sub`.
func (v *AppleVerifier) Verify(ctx context.Context, token string) (string, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", ErrTokenMalformed
	}
	headerJSON, err := b64Decode(parts[0])
	if err != nil {
		return "", ErrTokenMalformed
	}
	var header struct {
		Alg string `json:"alg"`
		Kid string `json:"kid"`
	}
	if err := json.Unmarshal(headerJSON, &header); err != nil || header.Kid == "" {
		return "", ErrTokenMalformed
	}
	key, err := v.keyForKID(ctx, header.Kid)
	if err != nil {
		return "", err
	}
	sig, err := b64Decode(parts[2])
	if err != nil {
		return "", ErrTokenMalformed
	}
	if err := verifySignature(header.Alg, parts[0]+"."+parts[1], sig, key); err != nil {
		return "", err
	}
	claims, err := decodeClaims(parts[1])
	if err != nil {
		return "", err
	}
	if err := checkExpiry(claims, v.Now()); err != nil {
		return "", err
	}
	if iss, _ := claims["iss"].(string); iss != v.issuer {
		return "", fmt.Errorf("%w: issuer %q", ErrTokenClaims, iss)
	}
	if !audienceMatches(claims["aud"], v.audience) {
		return "", fmt.Errorf("%w: audience mismatch", ErrTokenClaims)
	}
	sub, _ := claims["sub"].(string)
	if sub == "" {
		return "", fmt.Errorf("%w: missing sub", ErrTokenClaims)
	}
	return sub, nil
}

func audienceMatches(aud any, want string) bool {
	switch v := aud.(type) {
	case string:
		return v == want
	case []any:
		for _, item := range v {
			if s, ok := item.(string); ok && s == want {
				return true
			}
		}
	}
	return false
}

func (v *AppleVerifier) keyForKID(ctx context.Context, kid string) (crypto.PublicKey, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	now := v.Now()
	fresh := now.Sub(v.fetchedAt) < jwksTTL
	if key, ok := v.keys[kid]; ok && fresh {
		return key, nil
	}
	if now.Sub(v.fetchedAt) < jwksRefetchInterval {
		if key, ok := v.keys[kid]; ok {
			return key, nil
		}
		return nil, ErrUnknownKeyID
	}
	if err := v.fetchLocked(ctx); err != nil {
		if key, ok := v.keys[kid]; ok {
			return key, nil
		}
		return nil, err
	}
	if key, ok := v.keys[kid]; ok {
		return key, nil
	}
	return nil, ErrUnknownKeyID
}

func (v *AppleVerifier) fetchLocked(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, v.jwksURL, nil)
	if err != nil {
		return err
	}
	resp, err := v.client.Do(req)
	if err != nil {
		return fmt.Errorf("auth: fetch JWKS: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("auth: fetch JWKS: status %d", resp.StatusCode)
	}
	var doc struct {
		Keys []jwkKey `json:"keys"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&doc); err != nil {
		return fmt.Errorf("auth: decode JWKS: %w", err)
	}
	keys := make(map[string]crypto.PublicKey, len(doc.Keys))
	for _, k := range doc.Keys {
		pub, err := k.publicKey()
		if err != nil {
			continue
		}
		keys[k.Kid] = pub
	}
	v.keys = keys
	v.fetchedAt = v.Now()
	return nil
}

type jwkKey struct {
	Kty string `json:"kty"`
	Kid string `json:"kid"`
	Crv string `json:"crv"`
	N   string `json:"n"`
	E   string `json:"e"`
	X   string `json:"x"`
	Y   string `json:"y"`
}

func (k jwkKey) publicKey() (crypto.PublicKey, error) {
	switch k.Kty {
	case "RSA":
		n, err := b64Decode(k.N)
		if err != nil {
			return nil, err
		}
		e, err := b64Decode(k.E)
		if err != nil {
			return nil, err
		}
		return &rsa.PublicKey{
			N: new(big.Int).SetBytes(n),
			E: int(new(big.Int).SetBytes(e).Int64()),
		}, nil
	case "EC":
		if k.Crv != "P-256" {
			return nil, fmt.Errorf("auth: unsupported curve %q", k.Crv)
		}
		x, err := b64Decode(k.X)
		if err != nil {
			return nil, err
		}
		y, err := b64Decode(k.Y)
		if err != nil {
			return nil, err
		}
		return &ecdsa.PublicKey{
			Curve: elliptic.P256(),
			X:     new(big.Int).SetBytes(x),
			Y:     new(big.Int).SetBytes(y),
		}, nil
	default:
		return nil, fmt.Errorf("auth: unsupported key type %q", k.Kty)
	}
}
