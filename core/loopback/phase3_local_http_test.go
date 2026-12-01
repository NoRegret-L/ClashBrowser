package browserloop

import (
 "encoding/json"
 "fmt"
 "io"
 "net"
 "net/http"
 "net/http/httptest"
 "net/url"
 "sync/atomic"
 "testing"
 "time"
)

// The browser remains HTTPS-only. This test verifies the underlying
// authenticated HTTP path using an explicit, test-only DIRECT rule.
func TestPhase3AuthenticatedLoopbackHTTP(t *testing.T) {
 for _, address := range []string{"127.0.0.1:0", "[::1]:0"} {
  t.Run(address, func(t *testing.T) {
   listener, err := net.Listen("tcp", address)
   if err != nil { t.Fatal(err) }
   var deniedHits atomic.Int32
   denied := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){deniedHits.Add(1);w.WriteHeader(200)}))
   defer denied.Close()
   origin := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
    if r.Header.Get("Proxy-Authorization") != "" || r.Header.Get("Authorization") != "" {
     t.Error("proxy credential reached origin")
     w.WriteHeader(http.StatusBadRequest)
     return
    }
    if r.URL.Path == "/redirect-out" {http.Redirect(w,r,denied.URL,http.StatusFound);return}
    if r.URL.Path == "/fake-proxy-auth" {
     w.Header().Set("Proxy-Authenticate", "Basic")
     w.WriteHeader(http.StatusProxyAuthRequired)
     return
    }
    if r.URL.Path == "/auth-required" {
     w.Header().Set("WWW-Authenticate", `Basic realm=""`)
     w.WriteHeader(http.StatusUnauthorized)
     return
    }
    if r.URL.Path != "/local-probe" { t.Error("unexpected origin request"); w.WriteHeader(400); return }
    _, _ = io.WriteString(w, "local-ok")
   }))
   // NewUnstartedServer allocates its own socket; replace and close that socket.
   _ = origin.Listener.Close()
   origin.Listener = listener
   origin.Start()
   defer origin.Close()
   target, err := url.Parse(origin.URL)
   if err != nil { t.Fatal(err) }
   rule := "IP-CIDR,127.0.0.1/32,DIRECT,no-resolve"
   if target.Hostname() == "::1" { rule = "IP-CIDR6,::1/128,DIRECT,no-resolve" }
   cfg, _ := json.Marshal(map[string]any{
    "proxies": []map[string]any{{"name":"fixture","type":"http","server":"127.0.0.1","port":1}},
    "rules": []string{rule,"MATCH,REJECT"},
   })
   cmd := func(action string) map[string]any {
    b,_ := json.Marshal(map[string]any{"action":action,"configJson":string(cfg),"homeDir":t.TempDir(),"localTargets":[]string{target.Host}})
    var result map[string]any
    if err := json.Unmarshal([]byte(Command(string(b))), &result); err != nil { t.Fatal(err) }
    return result
   }
   res := cmd("start")
   if res["ready"] != true || res["localOnly"] != true { t.Fatal("native local-only listener did not start") }
   defer func(){ if cmd("stop")["stopped"] != true { t.Error("native stop failed") } }()
   proxy, _ := url.Parse(fmt.Sprintf("http://127.0.0.1:%.0f",res["port"]))
   transport := &http.Transport{Proxy:http.ProxyURL(proxy)}
   defer transport.CloseIdleConnections()
   client := &http.Client{Transport:transport, Timeout:5*time.Second}
   response, err := client.Get(origin.URL+"/local-probe")
   if err != nil { t.Fatal(err) }
   _ = response.Body.Close()
   if response.StatusCode != http.StatusProxyAuthRequired { t.Fatalf("unauthenticated result: %d", response.StatusCode) }
   proxy.User = url.UserPassword(res["username"].(string),res["password"].(string))
   authenticated := &http.Transport{Proxy:http.ProxyURL(proxy)}
   defer authenticated.CloseIdleConnections()
   client.Transport = authenticated
   response, err = client.Get(origin.URL+"/local-probe")
   if err != nil { t.Fatal(err) }
   body, err := io.ReadAll(response.Body)
   _ = response.Body.Close()
   if err != nil || response.StatusCode != http.StatusOK || string(body) != "local-ok" {
    t.Fatal("authenticated loopback HTTP failed")
   }
   if target.Hostname()=="127.0.0.1" {
    response,err=client.Get("http://localhost:"+target.Port()+"/local-probe")
    if err!=nil{t.Fatal(err)}
    _=response.Body.Close()
    if response.StatusCode!=http.StatusOK{t.Fatal("localhost pin failed")}
   }
   // An unapproved hostname cannot be authorized by a DNS answer. The
   // strict isolated session must reject it without dialing the origin.
   response,err=client.Get("http://unapproved.invalid:"+target.Port()+"/local-probe")
   if err==nil{_ = response.Body.Close();if response.StatusCode<400{t.Fatal("unapproved origin accepted")}}
   // A redirect and an explicit request must both fail before the unauthorized origin.
   for _,targetURL:=range []string{denied.URL,origin.URL+"/redirect-out"} {
    response,err=client.Get(targetURL)
    if err==nil{_ = response.Body.Close();if response.StatusCode<400{t.Fatal("unapproved origin accepted")}}
   }
   if deniedHits.Load()!=0{t.Fatal("unapproved origin received a request")}
   response, err = client.Get(origin.URL+"/auth-required")
   if err != nil { t.Fatal(err) }
   _ = response.Body.Close()
   if response.StatusCode != http.StatusUnauthorized || response.Header.Get("WWW-Authenticate") != `Basic realm=""` || response.Header.Get("Proxy-Authenticate") != "" {
    t.Fatal("origin authentication challenge not isolated from proxy authentication")
   }
   response, err = client.Get(origin.URL+"/fake-proxy-auth")
   if err != nil { t.Fatal(err) }
   _ = response.Body.Close()
   if response.StatusCode != http.StatusBadGateway || response.Header.Get("Proxy-Authenticate") != "" {
    t.Fatal("upstream 407 was forwarded as local proxy authentication")
   }
  })
 }
}
