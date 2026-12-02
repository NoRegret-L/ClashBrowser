package browserloop

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestParseSubscriptionReturnsOnlyValidatedNodes(t *testing.T) {
	source := `proxies:
  - name: "node-a"
    type: "ss"
    server: "proxy.example.com"
    port: 443
    cipher: "aes-128-gcm"
    password: "secret"
proxy-groups:
  - name: "all"
    type: "select"
    proxies: ["node-a"]
rules:
  - "MATCH,DIRECT"
tun:
  enable: true
`
	var result struct {
		OK      bool             `json:"ok"`
		Nodes   []map[string]any `json:"nodes"`
		Ignored []string         `json:"ignoredSections"`
	}
	if err := json.Unmarshal([]byte(parseSubscription(source)), &result); err != nil {
		t.Fatal(err)
	}
	if !result.OK || len(result.Nodes) != 1 {
		t.Fatalf("unexpected parse result: %+v", result)
	}
	if result.Nodes[0]["name"] != "node-a" || result.Nodes[0]["type"] != "ss" {
		t.Fatalf("unexpected node projection: %+v", result.Nodes[0])
	}
	if len(result.Ignored) != 3 {
		t.Fatalf("expected proxy-groups, rules and tun to be ignored, got %+v", result.Ignored)
	}
}

func TestParseSubscriptionRejectsUnsupportedProtocolsAndDuplicateNames(t *testing.T) {
	unsupported := `proxies:
  - name: "node-a"
    type: "hysteria2"
    server: "proxy.example.com"
    port: 443
    password: "secret"
`
	duplicate := `proxies:
  - name: "node-a"
    type: "http"
    server: "proxy.example.com"
    port: 8080
  - name: "node-a"
    type: "http"
    server: "proxy2.example.com"
    port: 8080
`
	for name, source := range map[string]string{"unsupported": unsupported, "duplicate": duplicate} {
		t.Run(name, func(t *testing.T) {
			var result map[string]any
			if err := json.Unmarshal([]byte(parseSubscription(source)), &result); err != nil {
				t.Fatal(err)
			}
			if result["ok"] != false {
				t.Fatalf("expected fail-closed parse rejection: %+v", result)
			}
		})
	}
}

func TestParseSubscriptionRejectsOversizedInput(t *testing.T) {
	result := parseSubscription(strings.Repeat("x", maxSubscriptionBytes+1))
	var response map[string]any
	if err := json.Unmarshal([]byte(result), &response); err != nil {
		t.Fatal(err)
	}
	if response["ok"] != false {
		t.Fatalf("expected size rejection: %+v", response)
	}
}
