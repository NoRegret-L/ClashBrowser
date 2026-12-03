package browserloop

import (
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"strings"

	C "github.com/metacubex/mihomo/constant"
)

type localTargetPolicy struct {
	targets   map[netip.AddrPort]struct{}
	proxyPort uint16
}

func localAddress(ip netip.Addr) bool {
	return ip.IsValid() && ip.Zone() == "" && !ip.Is4In6() && (ip.IsLoopback() || ip.IsPrivate())
}

func newLocalTargetPolicy(values []string) (*localTargetPolicy, error) {
	p := &localTargetPolicy{targets: map[netip.AddrPort]struct{}{}}
	for _, value := range values {
		target, err := netip.ParseAddrPort(value)
		if err != nil || target.Port() == 0 || !localAddress(target.Addr()) {
			return nil, errors.New("invalid local target")
		}
		p.targets[target] = struct{}{}
	}
	if len(p.targets) == 0 {
		return nil, errors.New("empty local targets")
	}
	return p, nil
}

func (p *localTargetPolicy) setProxyPort(port uint16) bool {
	p.proxyPort = port
	for target := range p.targets {
		if target.Addr().IsLoopback() && target.Port() == port {
			return false
		}
	}
	return port != 0
}

func (p *localTargetPolicy) matchesStrictProjection(data []byte) bool {
	var cfg struct {
		Rules         []string       "json:\"rules\""
		RuleProviders map[string]any "json:\"rule-providers\""
	}
	if json.Unmarshal(data, &cfg) != nil || len(cfg.RuleProviders) != 0 ||
		len(cfg.Rules) == 0 || cfg.Rules[len(cfg.Rules)-1] != "MATCH,REJECT" {
		return false
	}
	expected := map[string]bool{}
	for target := range p.targets {
		ip := target.Addr()
		typ := "IP-CIDR"
		if ip.Is6() {
			typ = "IP-CIDR6"
		}
		expected[typ+","+netip.PrefixFrom(ip, ip.BitLen()).String()+",DIRECT,no-resolve"] = true
	}
	for _, rule := range cfg.Rules[:len(cfg.Rules)-1] {
		if expected[rule] {
			delete(expected, rule)
			continue
		}
		parts := strings.Split(rule, ",")
		if len(parts) < 3 || (parts[2] != "BROWSER-PROXY" && parts[2] != "REJECT") {
			return false
		}
	}
	return len(expected) == 0
}

func (p *localTargetPolicy) pin(host string, ip netip.Addr, port uint16) (netip.AddrPort, bool) {
	if host != "" {
		var literal netip.Addr
		if strings.EqualFold(host, "localhost") {
			literal = netip.MustParseAddr("127.0.0.1")
		} else {
			normalizedHost := strings.TrimPrefix(strings.TrimSuffix(host, "]"), "[")
			var err error
			literal, err = netip.ParseAddr(normalizedHost)
			if err != nil {
				return netip.AddrPort{}, false
			}
		}
		if ip.IsValid() && ip != literal {
			return netip.AddrPort{}, false
		}
		ip = literal
	}
	if !localAddress(ip) || port == 0 || p.proxyPort == 0 || (ip.IsLoopback() && port == p.proxyPort) {
		return netip.AddrPort{}, false
	}
	target := netip.AddrPortFrom(ip, port)
	_, ok := p.targets[target]
	return target, ok
}

func isLocalDestination(metadata *C.Metadata) bool {
	if metadata == nil {
		return false
	}
	if localAddress(metadata.DstIP) {
		return true
	}
	host := strings.TrimSpace(metadata.Host)
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip, err := netip.ParseAddr(strings.TrimPrefix(strings.TrimSuffix(host, "]"), "["))
	return err == nil && localAddress(ip)
}

type localTargetTunnel struct {
	C.Tunnel
	policy *localTargetPolicy
}

func (t *localTargetTunnel) HandleTCPConn(conn net.Conn, metadata *C.Metadata) {
	if metadata == nil {
		_ = conn.Close()
		return
	}
	if !isLocalDestination(metadata) {
		t.Tunnel.HandleTCPConn(conn, metadata)
		return
	}
	target, ok := t.policy.pin(metadata.Host, metadata.DstIP, metadata.DstPort)
	if !ok {
		_ = conn.Close()
		return
	}
	pinned := *metadata
	pinned.Host = ""
	pinned.DstIP = target.Addr()
	pinned.DstPort = target.Port()
	t.Tunnel.HandleTCPConn(conn, &pinned)
}
