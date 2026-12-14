package main

import "strings"

// DoctorFinding is one health-check line from the script's `--dogrula`
// environment doctor (level is OK, UYARI or BILGI).
type DoctorFinding struct {
	Level string `json:"level"`
	Text  string `json:"text"`
}

// parseDoctorFindings extracts the doctor's [OK]/[UYARI]/[BILGI] lines.
// Lines without a level marker (config dump, headers) are ignored.
func parseDoctorFindings(out string) []DoctorFinding {
	var findings []DoctorFinding
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		for _, level := range []string{"OK", "UYARI", "BILGI"} {
			prefix := "[" + level + "] "
			if strings.HasPrefix(line, prefix) {
				findings = append(findings, DoctorFinding{Level: level, Text: strings.TrimPrefix(line, prefix)})
				break
			}
		}
	}
	return findings
}

// DoctorHealth runs the read-only --dogrula doctor and returns its findings.
func (a *App) DoctorHealth() ([]DoctorFinding, error) {
	out, err := a.runScript("--dogrula")
	if err != nil {
		return nil, err
	}
	return parseDoctorFindings(out), nil
}
