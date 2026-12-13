package main

import (
	"strconv"
	"strings"
)

// TrashStatusInfo is the parsed summary of `--cop-kutusu-durum`.
type TrashStatusInfo struct {
	Root            string `json:"root"`
	TotalText       string `json:"totalText"`
	TotalBytes      int64  `json:"totalBytes"`
	Sessions        int    `json:"sessions"`
	OldestName      string `json:"oldestName"`
	OldestAgeDays   int    `json:"oldestAgeDays"`
	OldestDate      string `json:"oldestDate"`
	RetentionDays   int    `json:"retentionDays"`
	MaxBytesText    string `json:"maxBytesText"`
	MaxSessionsText string `json:"maxSessionsText"`
	NextPrune       string `json:"nextPrune"`
}

// parseTrashStatus reads the human-readable status lines printed by the
// script. Unknown lines are ignored so future additions stay compatible.
func parseTrashStatus(out string) TrashStatusInfo {
	var st TrashStatusInfo
	for _, line := range strings.Split(out, "\n") {
		switch {
		case strings.HasPrefix(line, "Çöp kutusu: "):
			st.Root = strings.TrimPrefix(line, "Çöp kutusu: ")
		case strings.HasPrefix(line, "Toplam boyut: "):
			v := strings.TrimPrefix(line, "Toplam boyut: ")
			if i := strings.Index(v, " ("); i >= 0 {
				st.TotalText = v[:i]
				inner := strings.TrimSuffix(v[i+2:], ")")
				inner = strings.TrimSuffix(inner, " bayt")
				st.TotalBytes, _ = strconv.ParseInt(strings.TrimSpace(inner), 10, 64)
			} else {
				st.TotalText = v
			}
		case strings.HasPrefix(line, "Oturum sayısı: "):
			st.Sessions, _ = strconv.Atoi(strings.TrimSpace(strings.TrimPrefix(line, "Oturum sayısı: ")))
		case strings.HasPrefix(line, "En eski oturum: "):
			v := strings.TrimPrefix(line, "En eski oturum: ")
			if v != "yok" {
				if i := strings.Index(v, " ("); i >= 0 {
					st.OldestName = v[:i]
					inner := strings.TrimSuffix(v[i+2:], ")")
					parts := strings.SplitN(inner, ", ", 2)
					if f := strings.Fields(parts[0]); len(f) > 0 {
						st.OldestAgeDays, _ = strconv.Atoi(f[0])
					}
					if len(parts) == 2 {
						st.OldestDate = parts[1]
					}
				} else {
					st.OldestName = v
				}
			}
		case strings.HasPrefix(line, "Saklama süresi: "):
			f := strings.Fields(strings.TrimPrefix(line, "Saklama süresi: "))
			if len(f) > 0 {
				st.RetentionDays, _ = strconv.Atoi(f[0])
			}
		case strings.HasPrefix(line, "Azami boyut: "):
			st.MaxBytesText = strings.TrimPrefix(line, "Azami boyut: ")
		case strings.HasPrefix(line, "Azami oturum: "):
			st.MaxSessionsText = strings.TrimPrefix(line, "Azami oturum: ")
		case strings.HasPrefix(line, "Sonraki otomatik budama: "):
			st.NextPrune = strings.TrimPrefix(line, "Sonraki otomatik budama: ")
		}
	}
	return st
}

// TrashStatus runs the read-only --cop-kutusu-durum summary.
func (a *App) TrashStatus() (TrashStatusInfo, error) {
	out, err := a.runScript("--cop-kutusu-durum")
	if err != nil {
		return TrashStatusInfo{}, err
	}
	return parseTrashStatus(out), nil
}

// EmptyTrash permanently deletes every trash session (--cop-kutusu-bosalt
// --evet); the script prints a verified receipt which the UI shows.
func (a *App) EmptyTrash() (string, error) {
	return a.runScript("--cop-kutusu-bosalt", "--evet")
}
