package auth

import (
	"fmt"
	"time"
)

type SessionSigner struct {
	secret []byte
	ttl    time.Duration
	Now    func() time.Time
}

func NewSessionSigner(secret []byte, ttl time.Duration) *SessionSigner {
	return &SessionSigner{secret: secret, ttl: ttl, Now: time.Now}
}

func (s *SessionSigner) Mint(userID string) (string, error) {
	now := s.Now()
	return SignHS256(Claims{
		"sub": userID,
		"iat": now.Unix(),
		"exp": now.Add(s.ttl).Unix(),
	}, s.secret)
}

func (s *SessionSigner) Verify(token string) (string, error) {
	claims, err := VerifyHS256(token, s.secret, s.Now())
	if err != nil {
		return "", err
	}
	sub, ok := claims["sub"].(string)
	if !ok || sub == "" {
		return "", fmt.Errorf("%w: missing sub", ErrTokenClaims)
	}
	return sub, nil
}
