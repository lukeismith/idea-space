package auth

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

const (
	testAudience = "com.lukesmith.ideaspace"
	testKID      = "test-key-1"
)

func newES256Key(t *testing.T) *ecdsa.PrivateKey {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	return key
}

func ecJWK(pub *ecdsa.PublicKey, kid string) map[string]string {
	x := make([]byte, 32)
	y := make([]byte, 32)
	pub.X.FillBytes(x)
	pub.Y.FillBytes(y)
	return map[string]string{
		"kty": "EC", "crv": "P-256", "kid": kid, "use": "sig", "alg": "ES256",
		"x": b64Encode(x), "y": b64Encode(y),
	}
}

func rsaJWK(pub *rsa.PublicKey, kid string) map[string]string {
	return map[string]string{
		"kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256",
		"n": b64Encode(pub.N.Bytes()),
		"e": b64Encode([]byte{1, 0, 1}),
	}
}

func jwksServer(t *testing.T, hits *atomic.Int32, keys ...map[string]string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if hits != nil {
			hits.Add(1)
		}
		json.NewEncoder(w).Encode(map[string]any{"keys": keys})
	}))
	t.Cleanup(srv.Close)
	return srv
}

func appleClaims(sub string) Claims {
	return Claims{
		"iss": AppleIssuer,
		"aud": testAudience,
		"exp": time.Now().Add(time.Hour).Unix(),
		"iat": time.Now().Unix(),
		"sub": sub,
	}
}

func TestAppleVerifyES256(t *testing.T) {
	key := newES256Key(t)
	var hits atomic.Int32
	srv := jwksServer(t, &hits, ecJWK(&key.PublicKey, testKID))
	v := NewAppleVerifier(srv.URL, AppleIssuer, testAudience)

	token, err := SignES256(appleClaims("apple-sub-1"), key, testKID)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	sub, err := v.Verify(t.Context(), token)
	if err != nil {
		t.Fatalf("verify: %v", err)
	}
	if sub != "apple-sub-1" {
		t.Fatalf("sub = %q, want apple-sub-1", sub)
	}

	// Second verification must hit the JWKS cache, not the network.
	if _, err := v.Verify(t.Context(), token); err != nil {
		t.Fatalf("verify (cached): %v", err)
	}
	if got := hits.Load(); got != 1 {
		t.Fatalf("JWKS fetched %d times, want 1", got)
	}
}

func TestAppleVerifyES256AudienceArray(t *testing.T) {
	key := newES256Key(t)
	srv := jwksServer(t, nil, ecJWK(&key.PublicKey, testKID))
	v := NewAppleVerifier(srv.URL, AppleIssuer, testAudience)

	claims := appleClaims("apple-sub-1")
	claims["aud"] = []string{"other.app", testAudience}
	token, err := SignES256(claims, key, testKID)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	if _, err := v.Verify(t.Context(), token); err != nil {
		t.Fatalf("verify: %v", err)
	}
}

func TestAppleVerifyRS256(t *testing.T) {
	rsaKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	srv := jwksServer(t, nil, rsaJWK(&rsaKey.PublicKey, testKID))
	v := NewAppleVerifier(srv.URL, AppleIssuer, testAudience)

	input, err := signingInput(map[string]any{"alg": "RS256", "typ": "JWT", "kid": testKID}, appleClaims("apple-sub-2"))
	if err != nil {
		t.Fatalf("signing input: %v", err)
	}
	sum := sha256.Sum256([]byte(input))
	sig, err := rsa.SignPKCS1v15(rand.Reader, rsaKey, crypto.SHA256, sum[:])
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	sub, err := v.Verify(t.Context(), input+"."+b64Encode(sig))
	if err != nil {
		t.Fatalf("verify: %v", err)
	}
	if sub != "apple-sub-2" {
		t.Fatalf("sub = %q, want apple-sub-2", sub)
	}
}

func TestAppleVerifyRejections(t *testing.T) {
	key := newES256Key(t)
	otherKey := newES256Key(t)
	srv := jwksServer(t, nil, ecJWK(&key.PublicKey, testKID))
	v := NewAppleVerifier(srv.URL, AppleIssuer, testAudience)

	cases := map[string]Claims{
		"wrong audience": {
			"iss": AppleIssuer, "aud": "com.example.other",
			"exp": time.Now().Add(time.Hour).Unix(), "sub": "s",
		},
		"wrong issuer": {
			"iss": "https://evil.example", "aud": testAudience,
			"exp": time.Now().Add(time.Hour).Unix(), "sub": "s",
		},
		"expired": {
			"iss": AppleIssuer, "aud": testAudience,
			"exp": time.Now().Add(-time.Hour).Unix(), "sub": "s",
		},
		"missing sub": {
			"iss": AppleIssuer, "aud": testAudience,
			"exp": time.Now().Add(time.Hour).Unix(),
		},
	}
	for name, claims := range cases {
		t.Run(name, func(t *testing.T) {
			token, err := SignES256(claims, key, testKID)
			if err != nil {
				t.Fatalf("sign: %v", err)
			}
			if _, err := v.Verify(t.Context(), token); err == nil {
				t.Fatal("token verified, want rejection")
			}
		})
	}

	t.Run("wrong signing key", func(t *testing.T) {
		token, err := SignES256(appleClaims("s"), otherKey, testKID)
		if err != nil {
			t.Fatalf("sign: %v", err)
		}
		if _, err := v.Verify(t.Context(), token); err == nil {
			t.Fatal("token with wrong key verified")
		}
	})

	t.Run("unknown kid", func(t *testing.T) {
		token, err := SignES256(appleClaims("s"), key, "nope")
		if err != nil {
			t.Fatalf("sign: %v", err)
		}
		if _, err := v.Verify(t.Context(), token); err == nil {
			t.Fatal("token with unknown kid verified")
		}
	})
}
