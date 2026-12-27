package browserloop

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestDownloadSubscriptionRequestsClashMetaYAML(t *testing.T) {
	const source = `proxies:
  - {name: fixture-vless, type: vless, server: proxy.example.com, port: 443, uuid: 00000000-0000-4000-8000-000000000001, tls: true, skip-cert-verify: false, network: ws, ws-opts: {path: /ws}}
  - {name: fixture-hysteria, type: hysteria2, server: proxy.example.com, port: 443, password: fixture}
`
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.UserAgent() != "Clash.Meta" || r.URL.RawQuery != "token=synthetic%2Bvalue" {
			http.Error(w, "unsupported client or changed query", http.StatusBadRequest)
			return
		}
		_, _ = w.Write([]byte(source))
	}))
	defer server.Close()
	target, err := url.Parse(server.URL + "/subscribe?token=synthetic%2Bvalue")
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		OK     bool
		Source string
	}
	if err := json.Unmarshal([]byte(downloadSubscription(target, server.Client().Transport)), &result); err != nil {
		t.Fatal(err)
	}
	if !result.OK || result.Source != source {
		t.Fatalf("expected the returned YAML to be preserved")
	}
	var parsed struct {
		OK               bool
		Nodes            []struct{ Type string }
		IgnoredNodeCount int
	}
	if err := json.Unmarshal([]byte(parseSubscription(result.Source)), &parsed); err != nil {
		t.Fatal(err)
	}
	if !parsed.OK || len(parsed.Nodes) != 1 || parsed.Nodes[0].Type != "vless" || parsed.IgnoredNodeCount != 1 {
		t.Fatalf("expected one supported VLESS node and one skipped Hysteria2 node")
	}
}

func TestDownloadSubscriptionDoesNotFollowRedirectOrExposeCredentials(t *testing.T) {
	const secret = "synthetic-secret"
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/subscribe" {
			http.Redirect(w, r, "/redirected?token="+secret, http.StatusFound)
			return
		}
		t.Error("subscription redirect was followed")
	}))
	defer server.Close()
	target, err := url.Parse(server.URL + "/subscribe?token=" + secret)
	if err != nil {
		t.Fatal(err)
	}
	result := downloadSubscription(target, server.Client().Transport)
	if !strings.Contains(result, "订阅链接发生跳转") || strings.Contains(result, secret) {
		t.Fatal("expected a redirect diagnostic without subscription credentials")
	}
}

func TestSubscriptionTimeoutDoesNotExposeCredentials(t *testing.T) {
	result := subscriptionNetworkFailure(&url.Error{
		Op: "Get", URL: "https://example.com/?token=synthetic-secret", Err: context.DeadlineExceeded,
	})
	if !strings.Contains(result, "超时") || strings.Contains(result, "synthetic-secret") {
		t.Fatal("expected a timeout diagnostic without subscription credentials")
	}
}
