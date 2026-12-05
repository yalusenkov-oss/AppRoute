// Signs releases. Used by release.sh:
//
//	release key <key file>                                     creates the key if needed and prints its public half
//	release issue <key file> <days>                            prints the id and a new access key for so many days from activation, 0 for no end
//	release revoke <key file> <ids...>                         prints the signed list of revoked keys
//	release sign <key file> <version> <notes> <exe> <mac zip>  prints the signed list of files
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

func main() {
	log.SetFlags(0)
	a := os.Args
	if len(a) == 3 && a[1] == "key" {
		seed, err := os.ReadFile(a[2])
		if os.IsNotExist(err) {
			_, private, _ := ed25519.GenerateKey(nil)
			seed = []byte(base64.StdEncoding.EncodeToString(private.Seed()))
			check(os.MkdirAll(filepath.Dir(a[2]), 0o700))
			err = os.WriteFile(a[2], seed, 0o600)
		}
		check(err)
		fmt.Println(base64.StdEncoding.EncodeToString(private(a[2]).Public().(ed25519.PublicKey)))
		return
	}
	if len(a) == 4 && a[1] == "issue" {
		days, err := strconv.Atoi(a[3])
		check(err)
		data := make([]byte, 8)
		rand.Read(data[:4])
		if days < 0 || days >= 10000 { // more would be read as a date, see access.go
			log.Fatal("the term must be below 10000 days")
		}
		binary.BigEndian.PutUint32(data[4:], uint32(days))
		id := hex.EncodeToString(data[:4])
		data = append(data, ed25519.Sign(private(a[2]), append([]byte("AppRoute key\n"), data...))...)
		fmt.Println(id, "AR-"+base64.RawURLEncoding.EncodeToString(data))
		return
	}
	if len(a) > 3 && a[1] == "revoke" {
		body := "AppRoute revoked\n" + strings.Join(a[3:], "\n")
		fmt.Printf("%s\n%s", base64.StdEncoding.EncodeToString(ed25519.Sign(private(a[2]), []byte(body))), body)
		return
	}
	if len(a) != 7 || a[1] != "sign" {
		log.Fatal("see the comment in this file")
	}
	body, err := json.Marshal(map[string]any{"version": a[3], "notes": a[4], "windows": file(a[5]), "mac": file(a[6])})
	check(err)
	fmt.Printf("%s\n%s", base64.StdEncoding.EncodeToString(ed25519.Sign(private(a[2]), body)), body)
}

func private(path string) ed25519.PrivateKey {
	text, err := os.ReadFile(path)
	check(err)
	seed, err := base64.StdEncoding.DecodeString(string(text))
	check(err)
	return ed25519.NewKeyFromSeed(seed)
}

func file(path string) map[string]string {
	data, err := os.ReadFile(path)
	check(err)
	return map[string]string{"file": filepath.Base(path), "sha256": fmt.Sprintf("%x", sha256.Sum256(data))}
}

func check(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
