package auth

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestSessionRoundTrip(t *testing.T) {
	signer := NewSessionSigner([]byte("secret"), 30*24*time.Hour)
	token, err := signer.Mint("user-123")
	if err != nil {
		t.Fatalf("mint: %v", err)
	}
	if strings.Count(token, ".") != 2 {
		t.Fatalf("token is not a JWT: %q", token)
	}
	got, err := signer.Verify(token)
	if err != nil {
		t.Fatalf("verify: %v", err)
	}
	if got != "user-123" {
		t.Fatalf("sub = %q, want user-123", got)
	}
}

func TestSessionExpired(t *testing.T) {
	signer := NewSessionSigner([]byte("secret"), 30*24*time.Hour)
	base := time.Date(2026, 7, 1, 0, 0, 0, 0, time.UTC)
	signer.Now = func() time.Time { return base }
	token, err := signer.Mint("user-123")
	if err != nil {
		t.Fatalf("mint: %v", err)
	}
	signer.Now = func() time.Time { return base.Add(31 * 24 * time.Hour) }
	if _, err := signer.Verify(token); !errors.Is(err, ErrTokenExpired) {
		t.Fatalf("err = %v, want ErrTokenExpired", err)
	}
}

func TestSessionWrongSecret(t *testing.T) {
	token, err := NewSessionSigner([]byte("secret-a"), time.Hour).Mint("user-123")
	if err != nil {
		t.Fatalf("mint: %v", err)
	}
	if _, err := NewSessionSigner([]byte("secret-b"), time.Hour).Verify(token); !errors.Is(err, ErrTokenSignature) {
		t.Fatalf("err = %v, want ErrTokenSignature", err)
	}
}

func TestSessionTampered(t *testing.T) {
	signer := NewSessionSigner([]byte("secret"), time.Hour)
	token, err := signer.Mint("user-123")
	if err != nil {
		t.Fatalf("mint: %v", err)
	}
	parts := strings.Split(token, ".")
	forged, err := SignHS256(Claims{
		"sub": "user-456",
		"exp": time.Now().Add(time.Hour).Unix(),
	}, []byte("attacker"))
	if err != nil {
		t.Fatalf("forge: %v", err)
	}
	tampered := parts[0] + "." + strings.Split(forged, ".")[1] + "." + parts[2]
	if _, err := signer.Verify(tampered); err == nil {
		t.Fatal("tampered token verified")
	}
}

func TestVerifyHS256RejectsOtherAlgs(t *testing.T) {
	// alg-confusion guard: a token claiming alg "none" (empty signature) must
	// not pass, no matter what the header says.
	header := b64Encode([]byte(`{"alg":"none","typ":"JWT"}`))
	claims := b64Encode([]byte(`{"sub":"user-123","exp":99999999999}`))
	if _, err := VerifyHS256(header+"."+claims+".", []byte("secret"), time.Now()); err == nil {
		t.Fatal("alg=none token verified")
	}
}

func TestVerifyHS256Malformed(t *testing.T) {
	for _, token := range []string{"", "a.b", "a.b.c.d", "!!.!!.!!"} {
		if _, err := VerifyHS256(token, []byte("secret"), time.Now()); err == nil {
			t.Fatalf("malformed token %q verified", token)
		}
	}
}
