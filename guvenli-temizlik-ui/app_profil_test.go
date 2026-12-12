package main

import (
	"strings"
	"testing"
)

func TestParseOSRelease(t *testing.T) {
	text := "NAME=\"Ubuntu\"\nPRETTY_NAME=\"Ubuntu 24.04 LTS\"\nID=ubuntu\n"
	if got := parseOSRelease(text); got != "Ubuntu 24.04 LTS" {
		t.Fatalf("parseOSRelease = %q, want Ubuntu 24.04 LTS", got)
	}
	if got := parseOSRelease("NAME=\"X\"\n"); got != "" {
		t.Fatalf("eksik PRETTY_NAME = %q, want boş", got)
	}
}

func TestParseCPUModel(t *testing.T) {
	text := "processor\t: 0\nmodel name\t: AMD Ryzen 7 8845HS\nflags\t\t: fpu\n"
	if got := parseCPUModel(text); got != "AMD Ryzen 7 8845HS" {
		t.Fatalf("parseCPUModel = %q", got)
	}
	if got := parseCPUModel("processor\t: 0\n"); got != "" {
		t.Fatalf("model name yokken = %q, want boş", got)
	}
}

func TestParseMeminfo(t *testing.T) {
	text := "MemTotal:       16384000 kB\nMemFree:         1024000 kB\nMemAvailable:    8192000 kB\n"
	total, avail := parseMeminfo(text)
	if total != 16384000*1024 {
		t.Fatalf("MemTotal bayta çevrilmedi: %d", total)
	}
	if avail != 8192000*1024 {
		t.Fatalf("MemAvailable bayta çevrilmedi: %d", avail)
	}
}

// envanter.tsv v1 fikstürü: durumu_yaz biçiminin aynısı. Bozuk satırlar
// (eksik alan, sayı olmayan) atlanır; sözlükler disk boyutuna göre sıralanır.
func TestParseInventoryState(t *testing.T) {
	var b strings.Builder
	b.WriteString("# envanter v1\n")
	b.WriteString("# created\t1700000000\n")
	b.WriteString("# home\t/home/elma\n")
	b.WriteString("# complete\t0\n")
	b.WriteString("# fs\t100000\t40000\t60000\n")
	b.WriteString("# dir1\t/home/elma/kucuk\t100\t90\t3\n")
	b.WriteString("# dir1\t/home/elma/buyuk\t900\t800\t2\n")
	b.WriteString("# dir2\t/home/elma/buyuk/alt\t700\t650\t1\n")
	b.WriteString("/a.bin\t1000\t512\t1700000000\t1700000000\t1\t2\t1\tfoo\t1\n")
	b.WriteString("/b.bin\t2000\t1024\t1700000000\t1700000000\t1\t3\t1\tbar\t1\n")
	b.WriteString("/c.bin\t3000\t2048\t1700000000\t1700000000\t1\t4\t2\tbaz\t0\n")
	b.WriteString("/bozuk.bin\t1\t2\t3\n")
	b.WriteString("/hatali.bin\tx\t512\t1700000000\t1700000000\t1\t2\t1\tfoo\t1\n")

	rem := parseInventoryState(b.String())
	if !rem.HasPrevious {
		t.Fatal("HasPrevious false, built-in satırlar var")
	}
	if rem.CreatedEpoch != 1700000000 {
		t.Fatalf("CreatedEpoch = %d", rem.CreatedEpoch)
	}
	if rem.Complete {
		t.Fatal("complete 0 okunmalıydı")
	}
	if rem.TrackedFiles != 3 {
		t.Fatalf("TrackedFiles = %d, want 3 (bozuk satırlar atlandı)", rem.TrackedFiles)
	}
	if rem.TotalDiskBytes != 512+1024+2048 {
		t.Fatalf("TotalDiskBytes = %d", rem.TotalDiskBytes)
	}
	if rem.TotalApparentBytes != 6000 {
		t.Fatalf("TotalApparentBytes = %d", rem.TotalApparentBytes)
	}
	if rem.Filesystem == nil || rem.Filesystem.AvailableBytes != 40000 {
		t.Fatalf("Filesystem = %+v", rem.Filesystem)
	}
	if len(rem.Dirs) != 2 || rem.Dirs[0].Path != "/home/elma/buyuk" {
		t.Fatalf("Dirs disk sırasına göre dizilmeli: %+v", rem.Dirs)
	}
	if rem.Dirs[0].Count != 2 || rem.Dirs[1].Bytes != 90 {
		t.Fatalf("Dir alanları yanlış: %+v", rem.Dirs)
	}
}

func TestParseInventoryStateEmpty(t *testing.T) {
	rem := parseInventoryState("")
	if rem.HasPrevious {
		t.Fatal("boş metin HasPrevious üretmemeli")
	}
	if !rem.Complete {
		t.Fatal("varsayılan Complete true olmalı (betik okuyucusuyla aynı)")
	}
}
