package main

import "testing"

// Doğrulama, betik yolundan önce gelir: boş liste ve bilinmeyen tür, betik
// bulunmasa bile anlaşılır hatalarla reddedilir.
func TestRemoveValidation(t *testing.T) {
	a := &App{}
	if _, err := a.RemovePackages(nil, false); err == nil {
		t.Fatal("boş paket listesi hata vermeli")
	}
	if _, err := a.RemoveApps("apt", []string{"bash"}); err == nil {
		t.Fatal("bilinmeyen uygulama türü hata vermeli")
	}
	if _, err := a.RemoveApps("snap", nil); err == nil {
		t.Fatal("boş uygulama listesi hata vermeli")
	}
}
