//go:build ignore

package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"text/template"
)

type nodeConfig struct {
	IPForKindLeaf  string `json:"ipForKindLeaf"`
	IPForKindLeaf2 string `json:"ipForKindLeaf2"`
}

type nodelinkFile struct {
	Nodes map[string]nodeConfig `json:"nodes"`
}

type nodeRow struct {
	Name           string
	IPForKindLeaf  string
	IPForKindLeaf2 string
}

type tmplData struct {
	Iface1 string
	Iface2 string
	Nodes  []nodeRow
}

func main() {
	nodelink := flag.String("nodelink", "", "path to nodelink.json")
	iface1 := flag.String("iface1", "", "underlay iface for leaf1")
	iface2 := flag.String("iface2", "", "underlay iface for leaf2")
	tmplPath := flag.String("template", "", "go text/template path")
	flag.Parse()

	if *nodelink == "" || *iface1 == "" || *iface2 == "" || *tmplPath == "" {
		fmt.Fprintf(os.Stderr, "usage: %s -nodelink <file> -iface1 <if> -iface2 <if> -template <file>\n", filepath.Base(os.Args[0]))
		os.Exit(2)
	}

	raw, err := os.ReadFile(*nodelink)
	if err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: reading nodelink: %v\n", err)
		os.Exit(1)
	}
	var nl nodelinkFile
	if err := json.Unmarshal(raw, &nl); err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: parsing nodelink: %v\n", err)
		os.Exit(1)
	}
	if len(nl.Nodes) == 0 {
		fmt.Fprintln(os.Stderr, "ERROR: nodelink has no nodes")
		os.Exit(1)
	}

	names := make([]string, 0, len(nl.Nodes))
	for name := range nl.Nodes {
		names = append(names, name)
	}
	sort.Strings(names)

	rows := make([]nodeRow, 0, len(names))
	for _, name := range names {
		nc := nl.Nodes[name]
		if nc.IPForKindLeaf == "" || nc.IPForKindLeaf2 == "" {
			fmt.Fprintf(os.Stderr, "ERROR: nodelink node %s: requires ipForKindLeaf and ipForKindLeaf2\n", name)
			os.Exit(1)
		}
		rows = append(rows, nodeRow{
			Name:           name,
			IPForKindLeaf:  nc.IPForKindLeaf,
			IPForKindLeaf2: nc.IPForKindLeaf2,
		})
	}

	tmpl, err := template.ParseFiles(*tmplPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: parsing template: %v\n", err)
		os.Exit(1)
	}
	if err := tmpl.Execute(os.Stdout, tmplData{
		Iface1: *iface1,
		Iface2: *iface2,
		Nodes:  rows,
	}); err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: rendering template: %v\n", err)
		os.Exit(1)
	}
}
