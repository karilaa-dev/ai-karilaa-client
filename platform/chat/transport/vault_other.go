//go:build !darwin

package main

// Development builds outside macOS keep sessions in this process only.
type ephemeral struct{ token string }

func newVault() vault                      { return &ephemeral{} }
func (v *ephemeral) load() (string, error) { return v.token, nil }
func (v *ephemeral) save(t string) error   { v.token = t; return nil }
func (v *ephemeral) clear() error          { v.token = ""; return nil }
