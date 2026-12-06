#!/usr/bin/env python3
"""Online BPM lookup for Diffuse's Live Beats.

Ports Diffuse for Windows' OnlineBpmService:
  1. Cider local API (ISRC / canonical title & artist when Cider is playing)
  2. Deezer by ISRC
  3. iTunes Search canonicalization + Deezer Search track BPM
  4. ReccoBeats preview MP3 audio-features fallback

Outputs one JSON object on stdout:
    {"bpm": 120.0, "source": "Deezer", "trackKey": "..."}
"""
import argparse
import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request
import uuid

UA = "DiffuseWindows/1.5"
TIMEOUT = 8
MAX_CACHE_ENTRIES = 128

MIDDOT_NOISE = re.compile(r"\s*[·•]\s+.*$")
PAREN_NOISE = re.compile(r"\s*[\(\[].*?[\)\]]")
FEAT_NOISE = re.compile(r"\s+(feat\.?|ft\.?)\s+.*$", re.I)
NON_WORD = re.compile(r"[^\w\s]+", re.U)
MULTI_SPACE = re.compile(r"\s+")


def clean_track_text(text):
    if not text or not text.strip():
        return ""
    s = MIDDOT_NOISE.sub("", text)
    s = PAREN_NOISE.sub("", s)
    s = FEAT_NOISE.sub("", s)
    return s.strip()


def normalize_key(text):
    if not text or not text.strip():
        return ""
    s = NON_WORD.sub(" ", text.lower())
    return MULTI_SPACE.sub(" ", s).strip()


def is_track_match(expected_artist, expected_title, cand_artist, cand_title):
    norm_exp_title = normalize_key(clean_track_text(expected_title))
    norm_cand_title = normalize_key(clean_track_text(cand_title))
    if not norm_exp_title or not norm_cand_title:
        return False
    if norm_cand_title not in norm_exp_title and norm_exp_title not in norm_cand_title:
        return False
    norm_exp_artist = normalize_key(clean_track_text(expected_artist))
    if not norm_exp_artist:
        return True
    norm_cand_artist = normalize_key(clean_track_text(cand_artist))
    return bool(norm_cand_artist) and (
        norm_cand_artist in norm_exp_artist or norm_exp_artist in norm_cand_artist
    )


def get_json(url, headers=None, timeout=TIMEOUT):
    hdr = {"User-Agent": UA}
    if headers:
        hdr.update(headers)
    req = urllib.request.Request(url, headers=hdr)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if resp.status < 200 or resp.status >= 300:
                return None
            return json.loads(resp.read().decode("utf-8", "replace"))
    except Exception:
        return None


def cider_token():
    base = os.environ.get("XDG_CONFIG_HOME", "").strip()
    if not base:
        base = os.path.join(os.path.expanduser("~"), ".config")
    path = os.path.join(base, "diffuse", "cider-token")
    try:
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def query_cider():
    token = cider_token()
    if not token:
        return None
    obj = get_json(
        "http://127.0.0.1:10767/api/v1/playback/now-playing",
        headers={"apptoken": token},
        timeout=1.5,
    )
    if isinstance(obj, dict) and isinstance(obj.get("info"), dict):
        info = obj["info"]
        return {
            "title": str(info.get("name") or ""),
            "artist": str(info.get("artistName") or ""),
            "isrc": str(info.get("isrc") or ""),
        }
    return None


def deezer_by_isrc(isrc):
    obj = get_json("https://api.deezer.com/track/isrc:" + urllib.parse.quote(isrc))
    if isinstance(obj, dict) and (obj.get("id") or 0) > 0:
        return {
            "id": int(obj["id"]),
            "bpm": float(obj.get("bpm") or 0.0),
            "preview": str(obj.get("preview") or ""),
        }
    return None


def itunes_search(artist, title):
    term = title if not artist else f"{artist} {title}"
    url = "https://itunes.apple.com/search?entity=song&limit=5&term=" + urllib.parse.quote(term)
    obj = get_json(url)
    results = obj.get("results") if isinstance(obj, dict) else None
    if not isinstance(results, list):
        return None
    for r in results:
        if not isinstance(r, dict):
            continue
        r_artist = str(r.get("artistName") or "")
        r_title = str(r.get("trackName") or "")
        if is_track_match(artist, title, r_artist, r_title):
            return {"artist": r_artist, "title": r_title}
    return None


def deezer_search(artist, title):
    term = title if not artist else f"{artist} {title}"
    url = "https://api.deezer.com/search?limit=5&q=" + urllib.parse.quote(term)
    obj = get_json(url)
    data = obj.get("data") if isinstance(obj, dict) else None
    if not isinstance(data, list) or not data:
        return None
    match = None
    for item in data:
        if not isinstance(item, dict):
            continue
        item_artist = str((item.get("artist") or {}).get("name") or "")
        if is_track_match(artist, title, item_artist, str(item.get("title") or "")):
            match = item
            break
    if not match or not match.get("id"):
        return None
    track = get_json(f"https://api.deezer.com/track/{int(match['id'])}")
    if not isinstance(track, dict):
        return None
    return {
        "id": int(track.get("id") or 0),
        "bpm": float(track.get("bpm") or 0.0),
        "preview": str(track.get("preview") or match.get("preview") or ""),
    }


def reccobeats_preview(preview_url):
    try:
        req = urllib.request.Request(preview_url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            mp3 = resp.read(4_800_001)
        if not mp3 or len(mp3) < 1024 or len(mp3) > 4_800_000:
            return 0.0
        boundary = uuid.uuid4().hex
        body = (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="audioFile"; filename="preview.mp3"\r\n'
            f"Content-Type: audio/mpeg\r\n\r\n"
        ).encode("utf-8") + mp3 + f"\r\n--{boundary}--\r\n".encode("utf-8")
        post = urllib.request.Request(
            "https://api.reccobeats.com/v1/analysis/audio-features",
            data=body,
            headers={
                "User-Agent": UA,
                "Content-Type": f"multipart/form-data; boundary={boundary}",
            },
            method="POST",
        )
        with urllib.request.urlopen(post, timeout=TIMEOUT) as resp:
            if resp.status < 200 or resp.status >= 300:
                return 0.0
            parsed = json.loads(resp.read().decode("utf-8", "replace"))
        tempo = float(parsed.get("tempo") or 0.0) if isinstance(parsed, dict) else 0.0
        return tempo if 20.0 < tempo <= 250.0 else 0.0
    except Exception:
        return 0.0


def resolve_bpm(title, artist, source):
    lookup_title = clean_track_text(title)
    lookup_artist = clean_track_text(artist)
    if not lookup_title:
        return 0.0, ""

    isrc = ""
    used_cider = False
    used_apple = False

    if "cider" in (source or "").lower():
        cider = query_cider()
        if cider:
            used_cider = True
            if cider["title"]:
                lookup_title = clean_track_text(cider["title"])
            if cider["artist"]:
                lookup_artist = clean_track_text(cider["artist"])
            isrc = cider["isrc"]

    if isrc:
        by_isrc = deezer_by_isrc(isrc)
        if by_isrc and by_isrc["bpm"] > 20.0:
            return by_isrc["bpm"], "Cider + Deezer" if used_cider else "Deezer ISRC"

    it = itunes_search(lookup_artist, lookup_title)
    if it and it["title"]:
        used_apple = True

    dz = deezer_search(lookup_artist, lookup_title)
    if (not dz or dz["bpm"] <= 20.0) and it:
        it_artist = clean_track_text(it["artist"])
        it_title = clean_track_text(it["title"])
        if it_title.lower() != lookup_title.lower() or it_artist.lower() != lookup_artist.lower():
            retry = deezer_search(it_artist, it_title)
            if retry:
                dz = retry

    if dz and dz["bpm"] > 20.0:
        src = "Cider + Deezer" if used_cider else ("Apple Music + Deezer" if used_apple else "Deezer")
        return dz["bpm"], src

    preview = dz["preview"] if dz else ""
    if preview:
        tempo = reccobeats_preview(preview)
        if tempo > 20.0:
            src = "Cider + ReccoBeats" if used_cider else ("Apple Music + ReccoBeats" if used_apple else "Online Audio")
            return tempo, src

    return 0.0, ""


def cache_path():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    return os.path.join(base, "diffuse", "bpm-cache.json")


def load_cache():
    try:
        with open(cache_path(), "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_cache(cache):
    try:
        path = cache_path()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(cache, f, ensure_ascii=False)
    except Exception:
        pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--title", default="")
    parser.add_argument("--artist", default="")
    parser.add_argument("--source", default="")
    parser.add_argument("--track-key", default="")
    args = parser.parse_args()

    out = {"bpm": 0.0, "source": "", "trackKey": args.track_key}
    if not args.title.strip():
        print(json.dumps(out))
        return

    key = normalize_key(args.artist) + "|" + normalize_key(args.title)
    cache = load_cache()
    if key in cache and isinstance(cache[key], dict):
        hit = cache[key]
        out["bpm"] = float(hit.get("bpm") or 0.0)
        out["source"] = str(hit.get("source") or "")
        print(json.dumps(out))
        return

    bpm, src = resolve_bpm(args.title, args.artist, args.source)
    out["bpm"] = round(bpm, 1) if bpm > 20.0 else 0.0
    out["source"] = src if bpm > 20.0 else ""
    if out["bpm"] > 20.0:
        cache[key] = {"bpm": out["bpm"], "source": out["source"]}
        while len(cache) > MAX_CACHE_ENTRIES:
            cache.pop(next(iter(cache)))
        save_cache(cache)
    print(json.dumps(out))


if __name__ == "__main__":
    main()
