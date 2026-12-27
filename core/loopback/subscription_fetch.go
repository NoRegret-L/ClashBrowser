package browserloop

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const subscriptionFetchTimeout = 45 * time.Second

// Subscription services often use the client name to select the response
// format. This token requests the Clash Meta YAML consumed by the importer.
const subscriptionUserAgent = "Clash.Meta"

// fetchSubscription is an explicit user-requested bootstrap fetch. It uses a
// direct, isolated HTTPS client, rejects redirects and bounds both time and
// response size. It never inherits system proxy environment variables.
func fetchSubscription(input string) string {
	if len(input) == 0 || len(input) > 2048 {
		return reply(map[string]any{"ok": false, "error": "请输入有效的 HTTPS 订阅地址。"})
	}
	target, err := url.ParseRequestURI(strings.TrimSpace(input))
	if err != nil || target.Scheme != "https" || target.Hostname() == "" ||
		target.User != nil || target.Fragment != "" {
		return reply(map[string]any{"ok": false, "error": "请输入有效的 HTTPS 订阅地址。"})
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
	defer transport.CloseIdleConnections()
	return downloadSubscription(target, transport)
}

func downloadSubscription(target *url.URL, transport http.RoundTripper) string {
	client := &http.Client{
		Transport: transport,
		Timeout:   subscriptionFetchTimeout,
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	ctx, cancel := context.WithTimeout(context.Background(), subscriptionFetchTimeout)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, target.String(), nil)
	if err != nil {
		return reply(map[string]any{"ok": false, "error": "无法创建订阅下载请求。"})
	}
	request.Header.Set("Accept", "application/yaml,text/yaml,text/plain,*/*;q=0.8")
	request.Header.Set("User-Agent", subscriptionUserAgent)

	response, err := client.Do(request)
	if err != nil {
		return subscriptionNetworkFailure(err)
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 && response.StatusCode < 400 && response.Header.Get("Location") != "" {
		return reply(map[string]any{"ok": false, "error": "订阅链接发生跳转，请使用服务商提供的 HTTPS 直连订阅地址。"})
	}
	if response.StatusCode != http.StatusOK {
		return reply(map[string]any{"ok": false, "error": fmt.Sprintf("订阅服务器返回 HTTP %d。", response.StatusCode)})
	}
	if response.ContentLength > maxSubscriptionBytes {
		return reply(map[string]any{"ok": false, "error": "订阅内容超过大小限制。"})
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, maxSubscriptionBytes+1))
	if err != nil {
		return subscriptionNetworkFailure(err)
	}
	if len(body) > maxSubscriptionBytes {
		return reply(map[string]any{"ok": false, "error": "订阅内容超过大小限制。"})
	}
	if len(body) == 0 {
		return reply(map[string]any{"ok": false, "error": "订阅服务器返回空内容。"})
	}
	return reply(map[string]any{"ok": true, "source": string(body)})
}

func subscriptionNetworkFailure(err error) string {
	var networkError net.Error
	if errors.As(err, &networkError) && networkError.Timeout() {
		return reply(map[string]any{"ok": false, "error": "连接订阅服务器超时，请检查当前网络能否访问订阅域名。"})
	}
	return reply(map[string]any{"ok": false, "error": "无法通过 HTTPS 下载订阅，请检查当前网络和订阅地址。"})
}
