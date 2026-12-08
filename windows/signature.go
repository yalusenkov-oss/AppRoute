package main

// Updates are signed by the author, so a changed file is never installed.

import (
	"crypto/ed25519"
	"encoding/base64"
)

func signedBy(public string, message, signature []byte) bool {
	key, err := base64.StdEncoding.DecodeString(public)
	return err == nil && len(key) == ed25519.PublicKeySize && ed25519.Verify(key, message, signature)
}
