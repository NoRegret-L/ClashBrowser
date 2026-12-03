package browserloop

import (
	"net"
	"net/netip"
	"testing"

	C "github.com/metacubex/mihomo/constant"
)

type captureLocalTunnel struct {
	C.Tunnel
	got *C.Metadata
}

func (c *captureLocalTunnel) HandleTCPConn(conn net.Conn, m *C.Metadata) {
	c.got = m
	_ = conn.Close()
}

func TestLocalTargetPolicy(t *testing.T) {
	p, err := newLocalTargetPolicy([]string{"127.0.0.1:8080", "[::1]:8080", "192.168.1.1:80", "[fd00::1]:443"})
	if err != nil || !p.setProxyPort(32123) {
		t.Fatal("valid policy rejected")
	}
	for _, bad := range []string{"0.0.0.0:80", "169.254.169.254:80", "[fe80::1]:80", "[::ffff:127.0.0.1]:80", "8.8.8.8:80", "localhost:80", "127.0.0.1:0"} {
		if _, err := newLocalTargetPolicy([]string{bad}); err == nil {
			t.Fatal("unsafe grant accepted", bad)
		}
	}
	self, _ := newLocalTargetPolicy([]string{"127.0.0.1:32123"})
	if self.setProxyPort(32123) {
		t.Fatal("proxy endpoint grant accepted")
	}
	for _, host := range []string{"localhost", "127.0.0.1", "[::1]"} {
		target, ok := p.pin(host, netip.Addr{}, 8080)
		if !ok {
			t.Fatal("pin failed", host)
		}
		if host != "[::1]" && target.String() != "127.0.0.1:8080" {
			t.Fatal("unexpected localhost pin", target)
		}
	}
	for _, host := range []string{"example.com", "localhost.", "router.local", "127.1", "::ffff:127.0.0.1"} {
		if _, ok := p.pin(host, netip.Addr{}, 8080); ok {
			t.Fatal("ambiguous or DNS target accepted", host)
		}
	}
	if _, ok := p.pin("example.com", netip.MustParseAddr("127.0.0.1"), 8080); ok {
		t.Fatal("DNS answer cannot authorize origin")
	}
	if _, ok := p.pin("localhost", netip.MustParseAddr("192.168.1.1"), 8080); ok {
		t.Fatal("conflicting metadata accepted")
	}
	if _, ok := p.pin("localhost", netip.Addr{}, 8081); ok {
		t.Fatal("ungranted port accepted")
	}
	if _, ok := p.pin("", netip.MustParseAddr("::1"), 8080); !ok {
		t.Fatal("IPv6 grant rejected")
	}
	capture := &captureLocalTunnel{}
	guard := &localTargetTunnel{Tunnel: capture, policy: p}
	a, b := net.Pipe()
	defer b.Close()
	original := &C.Metadata{Host: "localhost", DstPort: 8080}
	guard.HandleTCPConn(a, original)
	if capture.got == nil || capture.got.Host != "" || capture.got.DstIP.String() != "127.0.0.1" || original.Host != "localhost" {
		t.Fatal("numeric destination not pinned")
	}
	capture.got = nil
	a, b = net.Pipe()
	defer b.Close()
	guard.HandleTCPConn(a, &C.Metadata{Host: "rebind.example", DstIP: netip.MustParseAddr("127.0.0.1"), DstPort: 8080})
	if capture.got != nil {
		t.Fatal("unauthorized hostname reached tunnel")
	}
}

func TestLocalTargetTunnelDelegatesExternalTraffic(t *testing.T) {
	capture := &captureLocalTunnel{}
	guard := &localTargetTunnel{
		Tunnel: capture,
		policy: &localTargetPolicy{targets: map[netip.AddrPort]struct{}{netip.MustParseAddrPort("192.168.1.1:80"): {}}},
	}
	a, b := net.Pipe()
	defer b.Close()
	metadata := &C.Metadata{Host: "example.com", DstIP: netip.MustParseAddr("93.184.216.34"), DstPort: 443}
	guard.HandleTCPConn(a, metadata)
	if capture.got != metadata {
		t.Fatal("non-local traffic must retain normal Mihomo routing")
	}
}

func TestLocalTargetTunnelRejectsUnapprovedPrivateTraffic(t *testing.T) {
	capture := &captureLocalTunnel{}
	guard := &localTargetTunnel{
		Tunnel: capture,
		policy: &localTargetPolicy{targets: map[netip.AddrPort]struct{}{netip.MustParseAddrPort("192.168.1.1:80"): {}}, proxyPort: 32123},
	}
	a, b := net.Pipe()
	defer b.Close()
	guard.HandleTCPConn(a, &C.Metadata{Host: "192.168.1.2", DstIP: netip.MustParseAddr("192.168.1.2"), DstPort: 80})
	if capture.got != nil {
		t.Fatal("unapproved private destination must not reach the tunnel")
	}
}
