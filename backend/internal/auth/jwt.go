package auth

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/hmac"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"strings"
	"time"
)

type Claims map[string]any

var (
	ErrTokenMalformed = errors.New("auth: malformed token")
	ErrTokenSignature = errors.New("auth: signature mismatch")
	ErrTokenExpired   = errors.New("auth: token expired")
	ErrTokenClaims    = errors.New("auth: claim validation failed")
)

func b64Encode(b []byte) string {
	return base64.RawURLEncoding.EncodeToString(b)
}

func b64Decode(s string) ([]byte, error) {
	return base64.RawURLEncoding.DecodeString(s)
}

func signingInput(header map[string]any, claims Claims) (string, error) {
	h, err := json.Marshal(header)
	if err != nil {
		return "", err
	}
	c, err := json.Marshal(claims)
	if err != nil {
		return "", err
	}
	return b64Encode(h) + "." + b64Encode(c), nil
}

func SignHS256(claims Claims, secret []byte) (string, error) {
	input, err := signingInput(map[string]any{"alg": "HS256", "typ": "JWT"}, claims)
	if err != nil {
		return "", err
	}
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte(input))
	return input + "." + b64Encode(mac.Sum(nil)), nil
}

// VerifyHS256 pins the algorithm to HS256: the header's alg is checked but
// never used to select a verification method, closing the alg-confusion hole.
func VerifyHS256(token string, secret []byte, now time.Time) (Claims, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return nil, ErrTokenMalformed
	}
	headerJSON, err := b64Decode(parts[0])
	if err != nil {
		return nil, ErrTokenMalformed
	}
	var header struct {
		Alg string `json:"alg"`
	}
	if err := json.Unmarshal(headerJSON, &header); err != nil {
		return nil, ErrTokenMalformed
	}
	if header.Alg != "HS256" {
		return nil, ErrTokenSignature
	}
	sig, err := b64Decode(parts[2])
	if err != nil {
		return nil, ErrTokenMalformed
	}
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte(parts[0] + "." + parts[1]))
	if !hmac.Equal(sig, mac.Sum(nil)) {
		return nil, ErrTokenSignature
	}
	claims, err := decodeClaims(parts[1])
	if err != nil {
		return nil, err
	}
	if err := checkExpiry(claims, now); err != nil {
		return nil, err
	}
	return claims, nil
}

func SignES256(claims Claims, key *ecdsa.PrivateKey, kid string) (string, error) {
	header := map[string]any{"alg": "ES256", "typ": "JWT"}
	if kid != "" {
		header["kid"] = kid
	}
	input, err := signingInput(header, claims)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256([]byte(input))
	r, s, err := ecdsa.Sign(rand.Reader, key, sum[:])
	if err != nil {
		return "", err
	}
	// JWT ES256 signatures are raw r||s, each zero-padded to 32 bytes.
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return input + "." + b64Encode(sig), nil
}

func verifySignature(alg, input string, sig []byte, key crypto.PublicKey) error {
	sum := sha256.Sum256([]byte(input))
	switch alg {
	case "ES256":
		pub, ok := key.(*ecdsa.PublicKey)
		if !ok || len(sig) != 64 {
			return ErrTokenSignature
		}
		r := new(big.Int).SetBytes(sig[:32])
		s := new(big.Int).SetBytes(sig[32:])
		if !ecdsa.Verify(pub, sum[:], r, s) {
			return ErrTokenSignature
		}
	case "RS256":
		pub, ok := key.(*rsa.PublicKey)
		if !ok {
			return ErrTokenSignature
		}
		if rsa.VerifyPKCS1v15(pub, crypto.SHA256, sum[:], sig) != nil {
			return ErrTokenSignature
		}
	default:
		return fmt.Errorf("%w: unsupported alg %q", ErrTokenSignature, alg)
	}
	return nil
}

func decodeClaims(part string) (Claims, error) {
	raw, err := b64Decode(part)
	if err != nil {
		return nil, ErrTokenMalformed
	}
	var claims Claims
	if err := json.Unmarshal(raw, &claims); err != nil {
		return nil, ErrTokenMalformed
	}
	return claims, nil
}

func checkExpiry(claims Claims, now time.Time) error {
	exp, ok := claims["exp"].(float64)
	if !ok {
		return fmt.Errorf("%w: missing exp", ErrTokenClaims)
	}
	if !now.Before(time.Unix(int64(exp), 0)) {
		return ErrTokenExpired
	}
	return nil
}
