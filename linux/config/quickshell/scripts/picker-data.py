"""Look up emoji, Unicode, exchange rates and time zones for the picker."""
import datetime as dt
import json
import re
import sys
import unicodedata
from zoneinfo import ZoneInfo, available_timezones


def emoji_catalog():
  # Use the English names and search annotations bundled with GTK 4. The
  # resource is registered by init_check even without a display.
  import gi
  gi.disable_legacy_autoinit()
  gi.require_version("Gtk", "4.0")
  from gi.repository import Gio, GLib, Gtk
  Gtk.init_check()
  data = Gio.resources_lookup_data("/org/gtk/libgtk/emoji/en.data", 0)
  catalog = GLib.Variant.new_from_bytes(GLib.VariantType.new("a(aussasasu)"), data, False)
  if not catalog.is_normal_form():
    raise ValueError("Unsupported GTK emoji catalog")
  result = []
  for codes, name, _, terms, _, _ in catalog.unpack():
    # GTK encodes the optional skin tone slot as a modifier.
    glyph = "".join(chr(c) for c in codes if c and not 0x1f3fb <= c <= 0x1f3ff)
    if glyph:
      result.append([glyph, name, " ".join(terms)])
  return result


def unicode_rows(text):
  def row(glyph):
    return {"glyph": glyph, "name": unicodedata.name(glyph), "detail": f"U+{ord(glyph):04X} · Copy character"}

  query = " ".join(text.upper().split())
  common = "←↑→↓↔⇒⇔±×÷≈≠≤≥∞√∑∫π•…–—‘’“”"
  if not query:
    return [row(g) for g in common]
  code = re.fullmatch(r"(?:U\+|0X)([0-9A-F]{1,6})|([0-9A-F]{4,6})", query)
  codes = []
  if code:
    value = int(code[1] or code[2], 16)
    if value <= sys.maxunicode and unicodedata.name(chr(value), None):
      codes.append(row(chr(value)))
    # A bare word like FACE can also be a name search.
    if code[1] or any(c.isdigit() for c in query):
      return codes

  words = query.replace("-", " ").split() or [query]
  matches = []
  for value in range(sys.maxunicode + 1):
    glyph = chr(value)
    name = unicodedata.name(glyph, "")
    if not name or not all(word in name for word in words):
      continue
    if name == query:
      return [row(glyph)]
    rank = 0 if glyph in common else 1 if unicodedata.category(glyph)[0] in "PS" else 2
    matches.append((rank, len(name), value))
  return codes + [row(chr(value)) for _, _, value in sorted(matches)[:50 - len(codes)]]


def normalize(zone):
  return re.sub(r"[\s_/-]+", "", zone.casefold())


def find_zones(text, zones):
  key = normalize(text)
  if key in ("", "local", "here"):
    return [None]
  if key in ("utc", "gmt"):
    return ["UTC"]
  matches = []
  for zone in zones:
    city = normalize(zone.rsplit("/", 1)[-1])
    path = normalize(zone)
    if key in path:
      matches.append((0 if key in (city, path) else 1 if city.startswith(key) else 2, zone))
  return [zone for _, zone in sorted(matches)[:12]]


def localize(clock, zone):
  # Round-trip both sides of a DST transition. Never normalize a nonexistent
  # time into a different hour or silently pick one of two possible instants.
  candidates = {}
  for fold in (0, 1):
    instant = clock.replace(tzinfo=zone, fold=fold).astimezone(dt.UTC)
    if instant.astimezone(zone).replace(tzinfo=None) == clock:
      candidates[instant] = instant.astimezone(zone)
  if len(candidates) != 1:
    raise ValueError("That time is skipped or repeated by daylight saving time")
  return next(iter(candidates.values()))


def time_zones(text, now):
  text = " ".join(text.casefold().split())
  if text.endswith(" to"):
    return []
  source, _, target = text.partition(" to ")
  if source.startswith("to "):
    source, target = "", source[3:]
  if source == "now":
    source = ""
  clock = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?:\s+(.+))?", source, re.I)
  if clock:
    hour, minute = int(clock[1]), int(clock[2] or 0)
    if hour > 23 or minute > 59 or (clock[3] and not 1 <= hour <= 12):
      raise ValueError("Invalid time")
    if clock[3]:
      hour = hour % 12 + 12 * (clock[3].lower() == "pm")
    source = clock[4] or ""
  elif not target:
    source, target = "", source
  if not source and not target:
    return []
  zones = [z for z in available_timezones() if "/" in z and not z.startswith(("Etc/", "posix/", "right/"))]
  rows = []
  for origin in find_zones(source, zones):
    tz = ZoneInfo(origin) if origin else None
    when = now.astimezone(tz)
    if clock:
      requested = dt.datetime.combine(when.date(), dt.time(hour, minute))
      when = localize(requested, tz)
    for dest in find_zones(target, zones):
      converted = when.astimezone(ZoneInfo(dest) if dest else None)
      value = converted.strftime("%Y-%m-%d %H:%M %Z")
      rows.append({
        "name": value, "symbol": "clock",
        "detail": f"{origin or 'Local'} {when:%H:%M} → {dest or 'Local'}",
      })
      if len(rows) == 12:
        return rows
  return rows


if __name__ == "__main__":
  if sys.argv[1] == "fx":
    from urllib.request import urlopen

    with urlopen("https://api.frankfurter.dev/v1/latest", timeout=3) as response:
      table = json.loads(response.read(65536))
    if table["base"] != "EUR" or table["amount"] != 1:
      raise ValueError("Unexpected exchange rate base")
    date = dt.date.fromisoformat(table["date"])
    rates = {code: rate for code, rate in table["rates"].items()
             if re.fullmatch("[A-Z]{3}", code) and type(rate) in (int, float) and 0 < rate < float("inf")}
    if rates:
      print(json.dumps({"date": date.isoformat(), "rates": {**rates, "EUR": 1}}))
  elif sys.argv[1] == "emoji":
    print(json.dumps(emoji_catalog(), ensure_ascii=False))
  elif sys.argv[1] == "unicode":
    print(json.dumps(unicode_rows(json.loads(sys.stdin.readline()))))
  elif sys.argv[1] == "tz":
    text = json.loads(sys.stdin.readline())
    try:
      print(json.dumps({"rows": time_zones(text, dt.datetime.now(dt.UTC))}))
    except ValueError as error:
      print(json.dumps({"error": str(error)}))
