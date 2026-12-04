"""Compile the real generated auth hook without fetching the native SDK."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
GO_TEST = r'''package http

import "testing"

func TestGeneratedChallenge(t *testing.T) {
    if got := clashBrowserProxyAuthChallenge(); got != "Basic" {
        t.Fatalf("initial challenge: %q", got)
    }
    SetClashBrowserAuthRealm("ClashBrowser-first")
    if got := clashBrowserProxyAuthChallenge(); got != "Basic realm=\"ClashBrowser-first\"" {
        t.Fatalf("first challenge: %q", got)
    }
    SetClashBrowserAuthRealm("ClashBrowser-next")
    if got := clashBrowserProxyAuthChallenge(); got != "Basic realm=\"ClashBrowser-next\"" {
        t.Fatalf("rotated challenge: %q", got)
    }
    SetClashBrowserAuthRealm("")
    if got := clashBrowserProxyAuthChallenge(); got != "Basic" {
        t.Fatalf("reset challenge: %q", got)
    }
}
'''

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    tunnel = root / "tunnel"
    listener = root / "listener/http"
    tunnel.mkdir()
    listener.mkdir(parents=True)
    (tunnel / "tunnel.go").write_text("\tproxy, rule, err = match(metadata, helper)\n")
    (listener / "proxy.go").write_text(
        '\t\tresp.Header.Set("Proxy-Authenticate", "Basic")\n'
        '\t\t\tremoveHopByHopHeaders(resp.Header)\n'
    )
    subprocess.run(
        [sys.executable, str(ROOT / "core/routehook/install.py"), str(root), "example.test/mihomo"],
        check=True,
    )
    (listener / "realm_test.go").write_text(GO_TEST)
    subprocess.run(
        ["go", "test", "-count=1", "clashbrowser_auth_realm.go", "realm_test.go"],
        cwd=listener,
        check=True,
    )
print("Generated proxy authentication realm regression passed")
