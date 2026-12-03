package browserloop

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestParseSubscriptionReturnsOnlyValidatedNodes(t *testing.T) {
	source := "proxies:\n" +
		"  - name: \"node-a\"\n" +
		"    type: \"ss\"\n" +
		"    server: \"proxy.example.com\"\n" +
		"    port: 443\n" +
		"    cipher: \"aes-128-gcm\"\n" +
		"    password: \"secret\"\n" +
		"proxy-groups:\n" +
		"  - name: \"all\"\n" +
		"    type: \"select\"\n" +
		"    proxies: [\"node-a\"]\n" +
		"rules:\n" +
		"  - \"MATCH,DIRECT\"\n" +
		"tun:\n" +
		"  enable: true\n"
	var result map[string]any
	if err := json.Unmarshal([]byte(parseSubscription(source)), &result); err != nil {
		t.Fatal(err)
	}
	nodes, _ := result["nodes"].([]any)
	ignored, _ := result["ignoredSections"].([]any)
	if result["ok"] != true || len(nodes) != 1 || len(ignored) != 3 || result["ignoredNodeCount"] != float64(0) {
		t.Fatalf("unexpected parse result: %+v", result)
	}

}

func TestParseSubscriptionIgnoresUnsupportedProtocols(t *testing.T) {
	source := "proxies:\n" +
		"  - name: \"node-a\"\n" +
		"    type: \"http\"\n" +
		"    server: \"proxy.example.com\"\n" +
		"    port: 8080\n" +
		"  - name: \"node-b\"\n" +
		"    type: \"hysteria2\"\n" +
		"    server: \"proxy.example.com\"\n" +
		"    port: 443\n" +
		"    password: \"secret\"\n"
	var result map[string]any
	if err := json.Unmarshal([]byte(parseSubscription(source)), &result); err != nil {
		t.Fatal(err)
	}
	nodes, _ := result["nodes"].([]any)
	if result["ok"] != true || len(nodes) != 1 || result["ignoredNodeCount"] != float64(1) {
		t.Fatalf("unsupported node should be skipped: %+v", result)
	}
}

func TestParseSubscriptionRejectsDuplicateSupportedNamesAndMalformedNodes(t *testing.T) {
	duplicate := "proxies:\n" +
		"  - name: \"node-a\"\n" +
		"    type: \"http\"\n" +
		"    server: \"proxy.example.com\"\n" +
		"    port: 8080\n" +
		"  - name: \"node-a\"\n" +
		"    type: \"socks5\"\n" +
		"    server: \"proxy2.example.com\"\n" +
		"    port: 8080\n"
	malformed := "proxies:\n" +
		"  - name: \"node-a\"\n" +
		"    type: \"ss\"\n" +
		"    server: \"proxy.example.com\"\n" +
		"    port: 443\n" +
		"    cipher: \"aes-128-gcm\"\n"
	for name, source := range map[string]string{"duplicate": duplicate, "malformed": malformed} {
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
