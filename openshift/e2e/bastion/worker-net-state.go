//go:build ignore

package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
)

type addrEntry struct {
	Node         string `json:"node"`
	Iface        string `json:"iface"`
	IP           string `json:"ip"`
	Plen         string `json:"plen"`
	CreatedLink  bool   `json:"createdLink"`
	AddedAddress bool   `json:"addedAddress"`
}

type labelEntry struct {
	Node  string `json:"node"`
	Key   string `json:"key"`
	Owned bool   `json:"owned"`
}

type stateFile struct {
	LabelKey string       `json:"labelKey"`
	Iface1   string       `json:"iface1"`
	Iface2   string       `json:"iface2"`
	Addrs    []addrEntry  `json:"addrs"`
	Labels   []labelEntry `json:"labels"`
}

func usage() {
	fmt.Fprintf(os.Stderr, `usage:
  %s init -file F -label-key K -iface1 I1 -iface2 I2
  %s add-addr -file F -node N -iface I -ip IP -plen P
  %s add-label -file F -node N -label-key K
  %s list-addrs -file F
  %s list-labels -file F
`, filepath.Base(os.Args[0]), filepath.Base(os.Args[0]), filepath.Base(os.Args[0]), filepath.Base(os.Args[0]), filepath.Base(os.Args[0]))
}

func loadState(path string) (stateFile, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return stateFile{}, err
	}
	var st stateFile
	if err := json.Unmarshal(raw, &st); err != nil {
		return stateFile{}, err
	}
	return st, nil
}

func saveState(path string, st stateFile) error {
	raw, err := json.MarshalIndent(st, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	return os.WriteFile(path, raw, 0o644)
}

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	cmd := os.Args[1]
	fs := flag.NewFlagSet(cmd, flag.ExitOnError)
	file := fs.String("file", "", "state file path")

	switch cmd {
	case "init":
		labelKey := fs.String("label-key", "", "")
		iface1 := fs.String("iface1", "", "")
		iface2 := fs.String("iface2", "", "")
		_ = fs.Parse(os.Args[2:])
		if *file == "" || *labelKey == "" || *iface1 == "" || *iface2 == "" {
			usage()
			os.Exit(2)
		}
		st := stateFile{
			LabelKey: *labelKey,
			Iface1:   *iface1,
			Iface2:   *iface2,
			Addrs:    []addrEntry{},
			Labels:   []labelEntry{},
		}
		if err := saveState(*file, st); err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}

	case "add-addr":
		node := fs.String("node", "", "")
		iface := fs.String("iface", "", "")
		ip := fs.String("ip", "", "")
		plen := fs.String("plen", "", "")
		_ = fs.Parse(os.Args[2:])
		if *file == "" || *node == "" || *iface == "" || *ip == "" || *plen == "" {
			usage()
			os.Exit(2)
		}
		st, err := loadState(*file)
		if err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}
		updated := false
		for i := range st.Addrs {
			a := &st.Addrs[i]
			if a.Node == *node && a.Iface == *iface && a.IP == *ip {
				a.Plen = *plen
				a.CreatedLink = true
				a.AddedAddress = true
				updated = true
				break
			}
		}
		if !updated {
			st.Addrs = append(st.Addrs, addrEntry{
				Node:         *node,
				Iface:        *iface,
				IP:           *ip,
				Plen:         *plen,
				CreatedLink:  true,
				AddedAddress: true,
			})
		}
		if err := saveState(*file, st); err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}

	case "add-label":
		node := fs.String("node", "", "")
		labelKey := fs.String("label-key", "", "")
		_ = fs.Parse(os.Args[2:])
		if *file == "" || *node == "" || *labelKey == "" {
			usage()
			os.Exit(2)
		}
		st, err := loadState(*file)
		if err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}
		for _, l := range st.Labels {
			if l.Node == *node && l.Key == *labelKey {
				return
			}
		}
		st.Labels = append(st.Labels, labelEntry{
			Node:  *node,
			Key:   *labelKey,
			Owned: true,
		})
		if err := saveState(*file, st); err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}

	case "list-addrs":
		_ = fs.Parse(os.Args[2:])
		if *file == "" {
			usage()
			os.Exit(2)
		}
		st, err := loadState(*file)
		if err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}
		for _, a := range st.Addrs {
			created, added := "0", "0"
			if a.CreatedLink {
				created = "1"
			}
			if a.AddedAddress {
				added = "1"
			}
			fmt.Printf("%s|%s|%s|%s|%s|%s\n", a.Node, a.Iface, a.IP, a.Plen, created, added)
		}

	case "list-labels":
		_ = fs.Parse(os.Args[2:])
		if *file == "" {
			usage()
			os.Exit(2)
		}
		st, err := loadState(*file)
		if err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: %v\n", err)
			os.Exit(1)
		}
		for _, l := range st.Labels {
			owned := "0"
			if l.Owned {
				owned = "1"
			}
			fmt.Printf("%s|%s|%s\n", l.Node, l.Key, owned)
		}

	default:
		usage()
		os.Exit(2)
	}
}
