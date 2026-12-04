package main

// Access keys. The author signs them, so they are checked without a server. The same rules are in Sources/Access.swift.

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"slices"
	"strings"
	"time"
)

// A key is AR- and base64 of: 4 bytes of id, the last valid day since 1970 (0 for no end), the signature.
const keyPrefix, keyLabel, revokedLabel = "AR-", "AppRoute key\n", "AppRoute revoked\n"

func signedBy(public string, message, signature []byte) bool {
	key, err := base64.StdEncoding.DecodeString(public)
	return err == nil && len(key) == ed25519.PublicKeySize && ed25519.Verify(key, message, signature)
}

// keyProblem returns an empty text for a valid key.
func keyProblem(key string, revoked []string, now time.Time) string {
	key = strings.Join(strings.Fields(key), "") // messengers may break a long line
	if key == "" {
		return "Нужен ключ доступа."
	}
	data, err := base64.RawURLEncoding.DecodeString(strings.TrimPrefix(key, keyPrefix))
	if err != nil || len(data) != 8+ed25519.SignatureSize || !signedBy(updateKey, append([]byte(keyLabel), data[:8]...), data[8:]) {
		return "Ключ не подходит. Проверь, что он скопирован целиком."
	}
	if slices.Contains(revoked, hex.EncodeToString(data[:4])) {
		return "Этот ключ отозван."
	}
	if day := int64(binary.BigEndian.Uint32(data[4:])); day != 0 && now.Unix()/86400 > day {
		return "Срок ключа закончился."
	}
	return ""
}

// findRevoked downloads the signed list of revoked keys. There is none until a key is revoked.
func findRevoked() []string {
	data, err := fetch(strings.TrimSuffix(updates, "/releases")+"/raw/HEAD/revoked.txt", 1<<20, 30*time.Second)
	if err != nil {
		return nil
	}
	first, body, _ := strings.Cut(string(data), "\n")
	signature, err := base64.StdEncoding.DecodeString(first)
	list, ok := strings.CutPrefix(body, revokedLabel)
	if err != nil || !ok || !signedBy(updateKey, []byte(body), signature) {
		return nil
	}
	return strings.Fields(list)
}
