// Package browserloop embeds Mihomo's HTTP protocol handler without a VPN.
package browserloop

import (
 "crypto/rand"
 "encoding/hex"
 "encoding/json"
 "errors"
 "net"
 "net/netip"
 "os"
 "path/filepath"
 "regexp"
 "strconv"
 "strings"
 "sync"

 "github.com/metacubex/mihomo/adapter/inbound"
 "github.com/metacubex/mihomo/component/auth"
 C "github.com/metacubex/mihomo/constant"
 "github.com/metacubex/mihomo/hub/executor"
 authstore "github.com/metacubex/mihomo/listener/auth"
 proxyhttp "github.com/metacubex/mihomo/listener/http"
 "github.com/metacubex/mihomo/tunnel"
)

var lifecycle sync.Mutex
var active *session
var sessionSequence uint64
var domain = regexp.MustCompile("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$")
var protocols = map[string]string{
 "http":"username password", "socks5":"username password",
 "ss":"cipher password", "trojan":"password network ws-opts",
 "vmess":"uuid alterId cipher network ws-opts",
 "vless":"uuid flow network ws-opts reality-opts",
}

type session struct {
 listener net.Listener
 mu sync.Mutex
 closed bool
 clients map[*tracked]struct{}
 providers []func() error
 inboundName string
 routes routeHistory
 localTargets *localTargetPolicy
}
type tracked struct { net.Conn; owner *session; once sync.Once }
func (c *tracked) Close() error {
 var err error
 c.once.Do(func(){ err=c.Conn.Close(); c.owner.mu.Lock(); delete(c.owner.clients,c); c.owner.mu.Unlock() })
 return err
}
func (s *session) serve(store auth.AuthStore) {
 for {
  conn,err:=s.listener.Accept()
  if err!=nil {return}
  s.mu.Lock()
  if s.closed {s.mu.Unlock(); conn.Close(); return}
  client:=&tracked{Conn:conn,owner:s}
  s.clients[client]=struct{}{}
  s.mu.Unlock()
  // CONNECT transfers ownership to Mihomo; close on session shutdown, not handler return.
  backend:=C.Tunnel(tunnel.Tunnel)
  if s.localTargets!=nil {backend=&localTargetTunnel{Tunnel:backend,policy:s.localTargets}}
  go proxyhttp.HandleConn(client,backend,store,inbound.WithInName(s.inboundName),inbound.WithSpecialRules(""))
 }
}
func (s *session) close() error {
 s.mu.Lock()
 s.closed=true
 clients:=make([]*tracked,0,len(s.clients))
 for c:=range s.clients {clients=append(clients,c)}
 s.mu.Unlock()
 var err error
 if s.listener!=nil {err=s.listener.Close()}
 for _,c:=range clients {c.Close()}
 for _,closeProvider:=range s.providers {if e:=closeProvider();e!=nil&&err==nil{err=e}}
 return err
}

// Rebuild the configuration at the native trust boundary. No arbitrary top-level
// settings or custom listeners, scripts, arbitrary providers, interface or dialer options.
func project(text,home string) ([]byte,error) {
 var raw struct { Proxies []map[string]any; Rules []string; RoutingMode string; AdBlock *bool }
 if json.Unmarshal([]byte(text),&raw)!=nil || len(raw.Proxies)!=1 {return nil,errors.New("invalid projection")}
 n:=raw.Proxies[0]
 name,ok:=n["name"].(string)
 if !ok || strings.TrimSpace(name)=="" || strings.ContainsAny(name,",\r\n\x00") {return nil,errors.New("invalid name")}
 switch strings.ToUpper(name) {case "DIRECT","REJECT","REJECT-DROP","PASS","COMPATIBLE","GLOBAL","BROWSER-PROXY":return nil,errors.New("reserved name")}
 typ,_:=n["type"].(string)
 fields,ok:=protocols[typ]; if !ok {return nil,errors.New("unsupported protocol")}
 allowed:=map[string]bool{}
 for _,k:=range strings.Fields("name type server port udp tls servername sni skip-cert-verify client-fingerprint "+fields){allowed[k]=true}
 for k,v:=range n {
  if !allowed[k] {return nil,errors.New("unsupported node field")}
  switch k {
  case "skip-cert-verify":if v!=false{return nil,errors.New("unsafe tls")}
  case "udp","tls":if _,ok:=v.(bool);!ok{return nil,errors.New("invalid boolean")}
  case "port","alterId":if p,ok:=v.(float64);!ok||p!=float64(int(p)){return nil,errors.New("invalid number")}
  case "ws-opts","reality-opts":
   m,ok:=v.(map[string]any);if !ok{return nil,errors.New("invalid transport")}
   for key,val:=range m {
    if k=="ws-opts"&&key=="headers" {
     h,ok:=val.(map[string]any);if !ok{return nil,errors.New("invalid headers")}
     for _,v:=range h{if _,ok:=v.(string);!ok{return nil,errors.New("invalid header")}}
    } else {
     if !(k=="ws-opts"&&key=="path"||k=="reality-opts"&&(key=="public-key"||key=="short-id")){return nil,errors.New("unsupported transport field")}
     if _,ok:=val.(string);!ok{return nil,errors.New("invalid transport field")}
    }
   }
  default:if _,ok:=v.(string);!ok{return nil,errors.New("invalid node field")}
  }
 }
 host,ok:=n["server"].(string);if !ok||host==""||strings.ContainsAny(host," \t\r\n/\\"){return nil,errors.New("invalid server")}
 port,ok:=n["port"].(float64);if !ok||port<1||port>65535{return nil,errors.New("invalid port")}
 if v,ok:=n["network"];ok&&v!="tcp"&&v!="ws"{return nil,errors.New("unsupported transport")}
 if len(raw.Rules)==0||raw.Rules[len(raw.Rules)-1]!="MATCH,REJECT"{return nil,errors.New("missing reject default")}
 for _,r:=range raw.Rules[:len(raw.Rules)-1] {
  p:=strings.Split(r,",")
  if len(p)<3||!(p[2]=="DIRECT"||p[2]=="BROWSER-PROXY"||p[2]=="REJECT"){return nil,errors.New("invalid rule")}
  switch p[0] {
  case "DOMAIN","DOMAIN-SUFFIX":
   if len(p)!=3||len(p[1])>253||!domain.MatchString(p[1]){return nil,errors.New("invalid domain rule")}
  case "IP-CIDR","IP-CIDR6":
   prefix,err:=netip.ParsePrefix(p[1])
   if len(p)!=4||p[3]!="no-resolve"||err!=nil||prefix.Addr().Is4In6()||(p[0]=="IP-CIDR")!=prefix.Addr().Is4(){return nil,errors.New("invalid IP rule")}
  default:return nil,errors.New("unsupported rule")
  }
 }
 mode:=raw.RoutingMode
 if mode=="" {mode="strict"}
 if mode!="strict"&&mode!="smart"&&mode!="global"{return nil,errors.New("unsupported routing mode")}
 rules:=raw.Rules
 providers:=map[string]any{}
 if mode=="smart"||mode=="global" {
  var err error
  providers,err=builtinProviders(home);if err!=nil{return nil,err}
  if mode=="smart" {rules=smartRules(raw.Rules[:len(raw.Rules)-1],raw.AdBlock==nil||*raw.AdBlock)} else {rules=globalRules(raw.Rules[:len(raw.Rules)-1],raw.AdBlock==nil||*raw.AdBlock)}
 }
 return json.Marshal(map[string]any{
  "allow-lan":false,"bind-address":"127.0.0.1","mode":"rule",
  "log-level":"silent","find-process-mode":"off","tun":map[string]any{"enable":false,"auto-route":false,"auto-redirect":false},
  "dns":map[string]any{"enable":false},"geo-auto-update":false,
  // Use the pinned core's existing address race, not a second DNS service
  // or application-level speculative connections. Routing is unchanged.
  "tcp-concurrent":true,
  "profile":map[string]any{"store-selected":false,"store-fake-ip":false},
  "proxies":[]any{n},"proxy-groups":[]any{map[string]any{"name":"BROWSER-PROXY","type":"select","proxies":[]string{name}}},
  "rules":rules,"rule-providers":providers,
 })
}

type request struct { Action string; ConfigJson string; Source string; URL string; HomeDir string; Host string; LocalTargets []string }
func reply(v map[string]any) string { b,_:=json.Marshal(v);return string(b) }
func failure() string {return reply(map[string]any{"ready":false,"error":"native operation failed"})}

// Commands expose lifecycle and read-only native route observations only.
func Command(input string)(out string) {
 var r request
 if json.Unmarshal([]byte(input),&r)!=nil{return failure()}
 if r.Action=="parse" { return parseSubscription(r.Source) }
 if r.Action=="fetchSubscription" { return fetchSubscription(r.URL) }
 lifecycle.Lock();defer lifecycle.Unlock()
 var pending *session
 defer func(){if recover()!=nil {tunnel.SetClashBrowserRouteObserver(nil);proxyhttp.SetClashBrowserAuthRealm("");if pending!=nil{pending.close()};if active!=nil{active.close();active=nil};tunnel.OnSuspend();out=failure()}}()
 switch r.Action {
 case "observedRoute":
  if active==nil{return failure()}
  return active.routes.reply(r.Host)
 case "stop":
  if active!=nil {tunnel.SetClashBrowserRouteObserver(nil);s:=active;active=nil;err:=s.close();proxyhttp.SetClashBrowserAuthRealm("");tunnel.OnSuspend();if err!=nil{return failure()}}
  return reply(map[string]any{"stopped":true})
 case "start":
  if active!=nil || !filepath.IsAbs(r.HomeDir){return failure()}
  cfgBytes,err:=project(r.ConfigJson,r.HomeDir);if err!=nil{return failure()}
  var localPolicy *localTargetPolicy
  if len(r.LocalTargets)>0 {
   localPolicy,err=newLocalTargetPolicy(r.LocalTargets);if err!=nil{return failure()}
   if !localPolicy.matchesStrictProjection(cfgBytes){return failure()}
  }
  if err=os.MkdirAll(r.HomeDir,0700);err!=nil{return failure()}
  C.SetHomeDir(r.HomeDir)
  cfg,err:=executor.ParseWithBytes(cfgBytes);if err!=nil||cfg.General.Tun.Enable{return failure()}
  secret:=make([]byte,56);if _,err=rand.Read(secret);err!=nil{return failure()}
  username:="cb-"+hex.EncodeToString(secret[:8])
  password:=hex.EncodeToString(secret[8:40])
  realm:="ClashBrowser-"+hex.EncodeToString(secret[40:])
  pending=&session{clients:map[*tracked]struct{}{}}
  for _,p:=range cfg.RuleProviders {
   if c,ok:=p.(interface{Close() error});ok {pending.providers=append(pending.providers,c.Close)}
  }
  // ApplyConfig can log provider load errors without returning them. Inspect
  // the actual loaded provider counts before opening the authenticated socket.
  executor.ApplyConfig(cfg,true)
  for _,p:=range cfg.RuleProviders {
   if p.Count()<=0 {pending.close();pending=nil;tunnel.OnSuspend();return failure()}
  }
  listener,err:=net.Listen("tcp4","127.0.0.1:0");if err!=nil{pending.close();pending=nil;tunnel.OnSuspend();return failure()}
  pending.listener=listener
  _,portText,err:=net.SplitHostPort(listener.Addr().String());if err!=nil{pending.close();pending=nil;tunnel.OnSuspend();return failure()}
  port,err:=strconv.Atoi(portText);if err!=nil{pending.close();pending=nil;tunnel.OnSuspend();return failure()}
  if localPolicy!=nil {
   if !localPolicy.setProxyPort(uint16(port)){pending.close();pending=nil;tunnel.OnSuspend();return failure()}
   pending.localTargets=localPolicy
  }
  // No imported listening ports, TUN, external controller, or VPN setup.
  store:=authstore.NewAuthStore(auth.NewAuthenticator([]auth.AuthUser{{User:username,Pass:password}}))
  sessionSequence++
  pending.inboundName="CLASHBROWSER-"+strconv.FormatUint(sessionSequence,10)
  observedSession:=pending
  tunnel.SetClashBrowserRouteObserver(func(m *C.Metadata,p C.Proxy,r C.Rule){observedSession.routes.observe(observedSession.inboundName,m,p,r)})
  active=pending;pending=nil
  proxyhttp.SetClashBrowserAuthRealm(realm)
  go active.serve(store)
  return reply(map[string]any{"ready":true,"host":"127.0.0.1","port":port,"tunEnabled":false,"username":username,"password":password,"realm":realm,"localOnly":localPolicy!=nil})
 default:return failure()
 }
}
