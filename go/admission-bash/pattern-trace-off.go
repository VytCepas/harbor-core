//go:build !rxlog

package main

func recordMatch(r *rx, s string) {}

func recordBackref(s string) {}
