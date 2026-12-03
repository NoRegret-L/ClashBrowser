package browserloop

import (
	"encoding/json"
	"strings"

	mihomoConfig "github.com/metacubex/mihomo/config"
)

const maxSubscriptionBytes = 8 * 1024 * 1024

func parseSubscription(source string) string {
	if len(source) == 0 || len(source) > maxSubscriptionBytes {
		return reply(map[string]any{"ok": false, "error": "invalid subscription size"})
	}
	raw, err := mihomoConfig.UnmarshalRawConfig([]byte(source))
	if err != nil || len(raw.Proxy) == 0 {
		return reply(map[string]any{"ok": false, "error": "invalid subscription"})
	}

	nodes := make([]map[string]any, 0, len(raw.Proxy))
	seen := make(map[string]struct{}, len(raw.Proxy))
	ignoredNodeCount := 0
	for _, node := range raw.Proxy {
		name, ok := node["name"].(string)
		if !ok || strings.TrimSpace(name) == "" || len(name) > 128 {
			return reply(map[string]any{"ok": false, "error": "invalid subscription"})
		}
		typ, ok := node["type"].(string)
		if !ok || typ == "" {
			return reply(map[string]any{"ok": false, "error": "invalid subscription"})
		}
		switch typ {
		case "http", "socks5", "ss", "trojan", "vmess", "vless":
		default:
			ignoredNodeCount++
			continue
		}
		if _, exists := seen[name]; exists {
			return reply(map[string]any{"ok": false, "error": "invalid subscription"})
		}
		seen[name] = struct{}{}

		switch typ {
		case "ss", "trojan":
			if value, ok := node["password"].(string); !ok || value == "" {
				return reply(map[string]any{"ok": false, "error": "invalid subscription"})
			}
		case "vmess", "vless":
			if value, ok := node["uuid"].(string); !ok || value == "" {
				return reply(map[string]any{"ok": false, "error": "invalid subscription"})
			}
		case "http", "socks5":
			_, hasUsername := node["username"]
			_, hasPassword := node["password"]
			if hasUsername != hasPassword {
				return reply(map[string]any{"ok": false, "error": "invalid subscription"})
			}
		}
		if typ == "ss" {
			if value, ok := node["cipher"].(string); !ok || value == "" {
				return reply(map[string]any{"ok": false, "error": "invalid subscription"})
			}
		}

		candidate, marshalErr := json.Marshal(map[string]any{
			"proxies": []map[string]any{node},
			"rules":   []string{"MATCH,REJECT"},
		})
		if marshalErr != nil {
			return reply(map[string]any{"ok": false, "error": "invalid subscription"})
		}
		if _, validationErr := project(string(candidate), ""); validationErr != nil {
			return reply(map[string]any{"ok": false, "error": "unsupported or invalid node"})
		}

		server, _ := node["server"].(string)
		port := numberValue(node["port"])
		nodes = append(nodes, map[string]any{
			"name":   name,
			"type":   typ,
			"server": server,
			"port":   port,
			"config": node,
		})
	}
	if len(nodes) == 0 {
		return reply(map[string]any{"ok": false, "error": "no supported nodes"})
	}

	ignored := make([]string, 0, 9)
	if len(raw.Rule) > 0 {
		ignored = append(ignored, "rules")
	}
	if len(raw.ProxyGroup) > 0 {
		ignored = append(ignored, "proxy-groups")
	}
	if len(raw.ProxyProvider) > 0 {
		ignored = append(ignored, "proxy-providers")
	}
	if len(raw.RuleProvider) > 0 {
		ignored = append(ignored, "rule-providers")
	}
	if raw.Tun.Enable {
		ignored = append(ignored, "tun")
	}
	if raw.DNS.Enable {
		ignored = append(ignored, "dns")
	}
	if len(raw.Listeners) > 0 {
		ignored = append(ignored, "listeners")
	}
	if raw.ExternalController != "" {
		ignored = append(ignored, "external-controller")
	}
	return reply(map[string]any{
		"ok":               true,
		"nodes":            nodes,
		"ignoredSections":  ignored,
		"ignoredNodeCount": ignoredNodeCount,
	})
}

func numberValue(value any) int {
	switch number := value.(type) {
	case int:
		return number
	case int32:
		return int(number)
	case int64:
		return int(number)
	case uint:
		return int(number)
	case uint32:
		return int(number)
	case uint64:
		return int(number)
	case float64:
		return int(number)
	case float32:
		return int(number)
	default:
		return 0
	}
}
