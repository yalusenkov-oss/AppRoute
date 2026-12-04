package main

// Finds and downloads new versions. Every release carries a list of its files signed with a key that only the
// author has, so a file changed by anyone else is never installed.

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// Set by build.sh. Without an address the program never looks for updates.
var version, updates, updateKey = "0", "", ""

type Update struct {
	Version string `json:"version"`
	Notes   string `json:"notes"`
	url     string
	sha256  string
}

// newer compares versions such as 1.10 and 1.9 by their numbers.
func newer(a, b string) bool {
	x, y := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < max(len(x), len(y)); i++ {
		var n, m int
		if i < len(x) {
			n, _ = strconv.Atoi(x[i])
		}
		if i < len(y) {
			m, _ = strconv.Atoi(y[i])
		}
		if n != m {
			return n > m
		}
	}
	return false
}

// parseUpdate reads a release list: the signature on the first line, then the signed JSON.
func parseUpdate(data []byte, key, base string) (*Update, error) {
	first, body, _ := bytes.Cut(data, []byte("\n"))
	signature, err := base64.StdEncoding.DecodeString(string(first))
	if err != nil || !signedBy(key, body, signature) {
		return nil, errors.New("неверная подпись")
	}
	var list struct {
		Update
		Windows struct{ File, SHA256 string }
	}
	if err := json.Unmarshal(body, &list); err != nil {
		return nil, err
	}
	if list.Windows.File == "" {
		return nil, errors.New("в выпуске нет версии для Windows")
	}
	u := list.Update
	u.url, u.sha256 = base+"/download/v"+u.Version+"/"+list.Windows.File, list.Windows.SHA256
	return &u, nil
}

func fetch(url string, limit int64, timeout time.Duration) ([]byte, error) {
	r, err := (&http.Client{Timeout: timeout}).Get(url)
	if err != nil {
		return nil, err
	}
	defer r.Body.Close()
	if r.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("сервер ответил %s", r.Status)
	}
	data, err := io.ReadAll(io.LimitReader(r.Body, limit+1))
	if err == nil && int64(len(data)) > limit {
		err = errors.New("файл слишком большой")
	}
	return data, err
}

// findUpdate returns nil when this version is the latest.
func findUpdate() (*Update, error) {
	data, err := fetch(updates+"/latest/download/update.json", 1<<16, 30*time.Second)
	if err != nil {
		return nil, err
	}
	u, err := parseUpdate(data, updateKey, updates)
	if err != nil || !newer(u.Version, version) {
		return nil, err
	}
	return u, nil
}

func (u *Update) matches(data []byte) bool {
	sum := sha256.Sum256(data)
	return strings.EqualFold(hex.EncodeToString(sum[:]), u.sha256)
}

func (u *Update) download() ([]byte, error) {
	data, err := fetch(u.url, 100<<20, 15*time.Minute)
	if err == nil && !u.matches(data) {
		err = errors.New("файл повреждён или подменён")
	}
	return data, err
}
