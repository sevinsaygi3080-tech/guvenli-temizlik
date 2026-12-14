#!/usr/bin/env python3
"""AT-SPI erişilebilirlik denetimi: çalışan Wails arayüzünün a11y ağacını
gez ve odaklanabilir öğelerin isim/rol sırasını raporla.

Kullanım:
    python3 scripts/atispi-denetim.py [--timeout 60] [--apps] [--out DOSYA]

Ortam: AT-SPI bus'un çalıştığı oturum gerekir (KDE/GNOME masaüstü).
Araç yalnız okuma yapar; uygulamayı başlatmaz/kapatmaz.
"""

import argparse
import json
import sys
import time

try:
    import gi
    gi.require_version("Atspi", "2.0")
    from gi.repository import Atspi  # noqa: E402
except Exception as exc:  # noqa: BLE001
    print(json.dumps({"hata": f"AT-SPI kullanılamıyor: {exc}"}, ensure_ascii=False))
    sys.exit(2)

ROLES_OF_INTEREST = {
    "push button", "toggle button", "check box", "radio button",
    "entry", "text", "tab", "tab list", "panel", "frame", "alert",
    "radio button", "menu", "menu item",
}

FOCUSABLE_ROLES = {
    "push button", "toggle button", "check box", "radio button",
    "entry", "tab", "link", "slider", "spin button", "combo box",
    "list box", "tree", "table",
}


def role_name(obj):
    try:
        return obj.get_role_name() or ""
    except Exception:
        return ""


def obj_name(obj):
    try:
        return (obj.get_name() or "").strip()
    except Exception:
        return ""


def children(obj):
    try:
        n = obj.get_child_count()
    except Exception:
        return []
    out = []
    for i in range(n):
        try:
            c = obj.get_child_at_index(i)
        except Exception:
            continue
        if c:
            out.append(c)
    return out


def is_focusable(obj):
    try:
        st = obj.get_state_set()
    except Exception:
        return False
    # STATE_FOCUSABLE bitini kontrol et (Atspi.StateType.FOCUSABLE)
    try:
        return st.contains(Atspi.StateType.FOCUSABLE)
    except Exception:
        return False


def walk(obj, depth=0, path=(), rows=None, focusables=None):
    if rows is None:
        rows = []
    if focusables is None:
        focusables = []
    role = role_name(obj)
    name = obj_name(obj)
    here = path + ((role, name),)
    if role or name:
        rows.append({
            "derinlik": depth,
            "rol": role,
            "ad": name,
            "yol": " > ".join(f"{r}:{n}" for r, n in here if r or n),
        })
    if role in FOCUSABLE_ROLES or is_focusable(obj):
        focusables.append({
            "sira": len(focusables) + 1,
            "rol": role,
            "ad": name,
            "odaklanabilir": is_focusable(obj),
        })
    for c in children(obj):
        walk(c, depth + 1, here, rows, focusables)


def find_target_app(desktop, needle="guvenli"):
    """Alt ağaçta adı needle içeren uygulama kökünü bulur."""
    result = []

    def rec(obj, depth=0):
        if result or depth > 8:
            return
        name = obj_name(obj)
        if needle.lower() in name.lower() and role_name(obj) == "application":
            result.append(obj)
            return
        for c in children(obj):
            rec(c, depth + 1)
            if result:
                return
    rec(desktop)
    return result[0] if result else None


def list_apps(desktop):
    apps = []

    def rec(obj, depth=0):
        if depth > 4:
            return
        if role_name(obj) == "application":
            apps.append(obj_name(obj))
            return
        for c in children(obj):
            rec(c, depth + 1)
    rec(desktop)
    return apps


def main():
    ap = argparse.ArgumentParser(description="AT-SPI odak/isim denetimi")
    ap.add_argument("--timeout", type=int, default=60)
    ap.add_argument("--apps", action="store_true",
                    help="yalnız uygulama listesini bas")
    ap.add_argument("--out", help="JSON çıktısını dosyaya yaz")
    ap.add_argument("--app", default="guvenli",
                    help="aramak istenen uygulama adı (alt dize)")
    args = ap.parse_args()

    deadline = time.time() + args.timeout
    desktop = None
    while time.time() < deadline:
        desktop = Atspi.get_desktop(0)
        if desktop is not None:
            break
        time.sleep(0.5)
    if desktop is None:
        out = {"hata": "AT-SPI masaüstü bulunamadı (timeout)"}
        print(json.dumps(out, ensure_ascii=False))
        sys.exit(3)

    if args.apps:
        print(json.dumps({"uygulamalar": list_apps(desktop)}, ensure_ascii=False, indent=2))
        return 0

    target = find_target_app(desktop, args.app)
    if target is None:
        out = {"hata": f"uygulama bulunamadı: {args.app}",
               "uygulamalar": list_apps(desktop)}
        txt = json.dumps(out, ensure_ascii=False, indent=2)
        print(txt)
        if args.out:
            open(args.out, "w", encoding="utf-8").write(txt)
        sys.exit(4)

    rows, focusables = [], []
    walk(target, 0, (), rows, focusables)

    unnamed = [f for f in focusables if not f["ad"]]
    report = {
        "uygulama": obj_name(target),
        "toplam_ogeler": len(rows),
        "odaklanabilir_sayisi": len(focusables),
        "adsiz_odaklanabilir": len(unnamed),
        "adsiz_liste": unnamed[:20],
        "odak_sirasi": focusables,
        "roller": sorted({r["rol"] for r in rows if r["rol"]}),
    }
    txt = json.dumps(report, ensure_ascii=False, indent=2)
    print(txt)
    if args.out:
        open(args.out, "w", encoding="utf-8").write(txt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
