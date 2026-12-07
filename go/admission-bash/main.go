package main

import (
	"io"
	"os"
)

func readAllStdin() ([]byte, error) { return io.ReadAll(os.Stdin) }

func main() {
	if len(os.Args) > 1 && len(os.Args[1]) > 2 && os.Args[1][:2] == "--" {
		if devMain(os.Args[1:]) {
			return
		}
	}
	os.Exit(runGuard())
}
