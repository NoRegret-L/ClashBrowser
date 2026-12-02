package browserloop

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const subscriptionFetchTimeout = 45 * time.Second

// fetchSubscription is an explicit user-requested bootstrap fetch. It uses a
// direct, isolated HTTPS client, rejects redirects and bounds both time and
// response size. It never inherits system proxy environment variables.
func fetchSubscription(input string) string {
	if len(input) == 0 || len(input) > 2048 {
		return reply(map[string]any{"ok": false, "error": "invalid subscription URL"})
	}
	target, err := url.ParseRequestURI(strings.TrimSpace(input))
	if err != nil || target.Scheme != "https" || target.Hostname() == "" ||
		target.User != nil || target.Fragment != "" {
		return reply(map[string]any{"ok": false, "error": "invalid subscription URL"})
	}

	transport := &http.Transport{
		Proxy: nil,
		DialContext: (&net.Dialer{
			Timeout:   15 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		TLSHandshakeTimeout:   15 * time.Second,
		ResponseHeaderTimeout: 15 * time.Second,
		IdleConnTimeout:       15 * time.Second,
		DisableKeepAlives:     true,
	}
	client := &http.Client{
		Transport: transport,
		Timeout:   subscriptionFetchTimeout,
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	defer transport.CloseIdleConnections()

	ctx, cancel := context.WithTimeout(context.Background(), subscriptionFetchTimeout)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, target.String(), nil)
	if err != nil {
		return reply(map[string]any{"ok": false, "error": "subscription download failed"})
	}
	request.Header.Set("Accept", "application/yaml,text/yaml,text/plain,*/*;q=0.8")
	request.Header.Set("User-Agent", "ClashBrowser/0.1.0")

	response, err := client.Do(request)
	if err != nil {
		return reply(map[string]any{"ok": false, "error": "subscription download failed"})
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK ||
		(response.ContentLength > maxSubscriptionBytes) {
		return reply(map[string]any{"ok": false, "error": "subscription download failed"})
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, maxSubscriptionBytes+1))
	if err != nil || len(body) == 0 || len(body) > maxSubscriptionBytes {
		return reply(map[string]any{"ok": false, "error": "subscription download failed"})
	}
	return reply(map[string]any{"ok": true, "source": string(body)})
}
