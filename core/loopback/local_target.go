package browserloop

import (
 "encoding/json"
 "errors"
 "net"
 "net/netip"
 "strings"

 C "github.com/metacubex/mihomo/constant"
)

// Local-only experimental session. No DNS names, wildcard grants or default
// direct routing. It is deliberately not wired to the production WebView.
type localTargetPolicy struct {
 targets map[netip.AddrPort]struct{}
 proxyPort uint16
}

func localAddress(ip netip.Addr) bool {
 return ip.IsValid() && ip.Zone()=="" && !ip.Is4In6() && (ip.IsLoopback() || ip.IsPrivate())
}

func newLocalTargetPolicy(values []string)(*localTargetPolicy,error){
 p:=&localTargetPolicy{targets:map[netip.AddrPort]struct{}{}}
 for _,value:=range values{
  target,err:=netip.ParseAddrPort(value)
  if err!=nil || target.Port()==0 || !localAddress(target.Addr()) {
   return nil,errors.New("invalid local target")
  }
  p.targets[target]=struct{}{}
 }
 if len(p.targets)==0{return nil,errors.New("empty local targets")}
 return p,nil
}

func (p *localTargetPolicy)setProxyPort(port uint16)bool{
 p.proxyPort=port
 for target:=range p.targets{
  if target.Addr().IsLoopback() && target.Port()==port{return false}
 }
 return port!=0
}

// Only exact approved addresses may have DIRECT rules in this isolated mode.
// Do not overwrite existing custom rules or silently change smart/global.
func(p *localTargetPolicy)matchesStrictProjection(data []byte)bool{
 var cfg struct{Rules []string `json:"rules"`; RuleProviders map[string]any `json:"rule-providers"`}
 if json.Unmarshal(data,&cfg)!=nil || len(cfg.RuleProviders)!=0 || len(cfg.Rules)==0 || cfg.Rules[len(cfg.Rules)-1]!="MATCH,REJECT"{return false}
 expected:=map[string]bool{}
 for target:=range p.targets{
  ip:=target.Addr()
  typ:="IP-CIDR";if ip.Is6(){typ="IP-CIDR6"}
  expected[typ+","+netip.PrefixFrom(ip,ip.BitLen()).String()+",DIRECT,no-resolve"]=true
 }
 for _,rule:=range cfg.Rules[:len(cfg.Rules)-1]{
  if expected[rule]{
   delete(expected,rule)
   continue
  }
  // User rules may still select the browser proxy or reject. A local-target
  // session must never introduce an additional DIRECT rule or a provider.
  parts:=strings.Split(rule,",")
  if len(parts)<3 || (parts[2]!="BROWSER-PROXY" && parts[2]!="REJECT"){return false}
 }
 return len(expected)==0
}

// Exact localhost is pinned to 127.0.0.1 rather than passed to a resolver.
// IPv6 loopback is granted by its literal ::1, never an inferred DNS answer.
func(p *localTargetPolicy)pin(host string,ip netip.Addr,port uint16)(netip.AddrPort,bool){
 if host!=""{
  var literal netip.Addr
  if strings.EqualFold(host,"localhost"){literal=netip.MustParseAddr("127.0.0.1")}else{
   var err error
   literal,err=netip.ParseAddr(host)
   if err!=nil{return netip.AddrPort{},false}
  }
  if ip.IsValid() && ip!=literal{return netip.AddrPort{},false}
  ip=literal
 }
 if !localAddress(ip)||port==0||p.proxyPort==0||ip.IsLoopback()&&port==p.proxyPort{return netip.AddrPort{},false}
 target:=netip.AddrPortFrom(ip,port)
 _,ok:=p.targets[target]
 return target,ok
}

type localTargetTunnel struct{C.Tunnel;policy *localTargetPolicy}

func(t *localTargetTunnel)HandleTCPConn(conn net.Conn,m *C.Metadata){
 if m==nil{_ = conn.Close();return}
 target,ok:=t.policy.pin(m.Host,m.DstIP,m.DstPort)
 if !ok{_ = conn.Close();return}
 // Pass a copy with only the authorized numeric destination, never a hostname.
 pinned:=*m
 pinned.Host=""
 pinned.DstIP=target.Addr()
 pinned.DstPort=target.Port()
 t.Tunnel.HandleTCPConn(conn,&pinned)
}
