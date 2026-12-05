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

// A key is AR- and base64 of: 4 bytes of id, 4 bytes of term, the signature. The term is 0 for no end, below termDays
// the number of days from activation, otherwise the last valid day since 1970 (keys issued before version 1.4).
const termDays = 10000

const keyPrefix, keyLabel, revokedLabel = "AR-", "AppRoute key\n", "AppRoute revoked\n"

func signedBy(public string, message, signature []byte) bool {
	key, err := base64.StdEncoding.DecodeString(public)
	return err == nil && len(key) == ed25519.PublicKeySize && ed25519.Verify(key, message, signature)
}

func today(now time.Time) int64 { return now.Unix() / 86400 }

// keyID returns the id of a valid key.
func keyID(key string) string {
	data, _ := base64.RawURLEncoding.DecodeString(strings.TrimPrefix(strings.Join(strings.Fields(key), ""), keyPrefix))
	return hex.EncodeToString(data[:min(4, len(data))])
}

// keyProblem returns an empty text for a valid key. activated has the day each key was first used here, by id.
func keyProblem(key string, revoked []string, activated map[string]int64, now time.Time) string {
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
	last := int64(binary.BigEndian.Uint32(data[4:]))
	if last == 0 {
		return ""
	}
	if last < termDays {
		start, ok := activated[keyID(key)]
		if !ok {
			return ""
		}
		last += start
	}
	if today(now) > last {
		return "Срок ключа закончился."
	}
	return ""
}

// countKey downloads a small file named after the key. GitHub counts the downloads, and that is how many people used the key.
func countKey(id string) bool {
	_, err := fetch(updates+"/download/keys/"+id+".txt", 1<<10, 30*time.Second)
	return err == nil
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
