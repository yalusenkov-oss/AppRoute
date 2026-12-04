// Writes rsrc_windows_amd64.syso, which gives the exe its icon. Run from the windows folder: go run ./tools/rsrc
package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"log"
	"os"
)

func main() {
	sizes := []int{16, 32, 48, 256}
	type res struct {
		typ, id uint32
		data    []byte
	}
	var list []res
	var group bytes.Buffer
	w := func(b *bytes.Buffer, v ...any) {
		for _, x := range v {
			binary.Write(b, binary.LittleEndian, x)
		}
	}
	w(&group, uint16(0), uint16(1), uint16(len(sizes)))
	for i, n := range sizes {
		png, err := os.ReadFile(fmt.Sprintf("icons/app%d.png", n))
		if err != nil {
			log.Fatal(err)
		}
		list = append(list, res{3, uint32(i + 1), png})
		w(&group, uint8(n), uint8(n), uint8(0), uint8(0), uint16(1), uint16(32), uint32(len(png)), uint16(i+1))
	}
	list = append(list, res{14, 1, group.Bytes()})

	// Directory tree: type -> id -> language -> data entry.
	const sub = 0x80000000
	k := len(sizes)
	dir := func(b *bytes.Buffer, entries int) { w(b, uint32(0), uint32(0), uint32(0), uint16(0), uint16(entries)) }
	rootSize := 16 + 2*8
	iconDir, groupDir := rootSize, rootSize+16+k*8
	langs := groupDir + 16 + 8
	entries := langs + len(list)*24
	dataAt := entries + len(list)*16
	var b bytes.Buffer
	dir(&b, 2)
	w(&b, uint32(3), uint32(sub|iconDir), uint32(14), uint32(sub|groupDir))
	dir(&b, k)
	for i := 0; i < k; i++ {
		w(&b, uint32(i+1), uint32(sub|(langs+i*24)))
	}
	dir(&b, 1)
	w(&b, uint32(1), uint32(sub|(langs+k*24)))
	for i := range list {
		dir(&b, 1)
		w(&b, uint32(0x409), uint32(entries+i*16))
	}
	at := dataAt
	for _, r := range list {
		w(&b, uint32(at), uint32(len(r.data)), uint32(0), uint32(0))
		at += (len(r.data) + 7) &^ 7
	}
	for _, r := range list {
		b.Write(r.data)
		b.Write(make([]byte, (8-len(r.data)%8)%8))
	}

	var o bytes.Buffer
	relocs := 60 + b.Len()
	w(&o, uint16(0x8664), uint16(1), uint32(0), uint32(relocs+len(list)*10), uint32(1), uint16(0), uint16(0))
	o.WriteString(".rsrc\x00\x00\x00")
	w(&o, uint32(0), uint32(0), uint32(b.Len()), uint32(60), uint32(relocs), uint32(0), uint16(len(list)), uint16(0), uint32(0x40000040))
	o.Write(b.Bytes())
	for i := range list {
		w(&o, uint32(entries+i*16), uint32(0), uint16(3)) // address relative to the image
	}
	o.WriteString(".rsrc\x00\x00\x00")
	w(&o, uint32(0), uint16(1), uint16(0), uint8(3), uint8(0), uint32(4))
	if err := os.WriteFile("rsrc_windows_amd64.syso", o.Bytes(), 0o644); err != nil {
		log.Fatal(err)
	}
}
