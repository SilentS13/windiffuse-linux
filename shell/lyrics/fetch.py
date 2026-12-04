#!/usr/bin/env python3
"""Lyrics lookup for Diffuse's wallpaper lyrics.

Port of Diffuse for Windows' LyricsRepository/LyricsParser. Tries the preferred
provider first, then the remaining providers; the first synced result wins,
otherwise the first plain-text result is used.

Output is one JSON object on stdout:

    {"provider": "...", "synced": true, "wordTiming": true, "duet": false,
     "lines": [{"t": 0, "end": 4200, "agent": null, "text": "...",
                "bg": null, "bgStart": 0, "bgEnd": 0,
                "words": [{"s": 0, "e": 500, "so": 0, "eo": 4}],
                "bgWords": [], "side": 0, "response": false}]}
"""
import argparse
import html
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

UA_DEFAULT = "DiffuseWindows/1.4"
UA_BROWSER = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
              "(KHTML, like Gecko) Chrome/124.0 Safari/537.36")
NETEASE_REFERER = "https://music.163.com/"
QQ_REFERER = "https://y.qq.com/portal/player.html"
MAX_DURATION_DIFF_MS = 20000
MAX_CANDIDATES = 3
MAX_CACHE_ENTRIES = 64
CACHE_SCHEMA = 5  # bump when cached classification changes
TIMEOUT = 7
PLUS_TIMEOUT = 12
# Release qualifiers that make a lyric sheet belong to a different recording.
VERSION_WORD = re.compile(
    r"\b(remix|acoustic|live|instrumental|karaoke|demo|piano|orchestral|"
    r"unplugged|extended|radio edit|sped up|slowed|nightcore)\b", re.I)
# Broader set kept in provider queries so the exact release can be matched
# ("Taylor's Version", remasters...); not treated as a conflict marker.
KEEP_QUALIFIER = re.compile(
    r"\b(remix|acoustic|live|instrumental|karaoke|demo|piano|orchestral|"
    r"unplugged|extended|radio edit|sped up|slowed|nightcore|version|"
    r"re-?recorded|remaster(?:ed)?)\b", re.I)
LYRIC_TAIL_SLACK_MS = 8000
PLUS_SERVERS = [
    "https://lyricsplus.binimum.org",
    "https://lyricsplus.prjktla.my.id",
    "https://lyricsplus.prjktla.workers.dev",
]
PROVIDERS = ["cider", "lyricsplus", "lrclib", "netease", "qqmusic", "applemusic"]

TIME_TAG = re.compile(r"\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]")
WORD_TAG = re.compile(r"<(\d+):(\d{2})(?:[.:](\d{1,3}))?>")
OFFSET_TAG = re.compile(r"^\[offset:([+-]?\d+)\]$", re.I)
VOICE_PREFIX = re.compile(r"^(v1|v2|1|2|M|F|D)\s*:\s*(.*)$")
BG_BRACKET = re.compile(r"\[bg:\s*(.*?)\]", re.I)
YRC_HEADER = re.compile(r"^\[(\d+),(\d+)\]")
YRC_WORD = re.compile(r"\((\d+),(\d+),-?\d+\)(.*?)(?=\(\d+,\d+,-?\d+\)|$)")
CREDIT_LINE = re.compile(
    r"^(作词|作曲|编曲|制作人|监制|混音|母带|录音|和声|吉他|贝斯|鼓|弦乐|词|曲|编|"
    r"lyrics|lyricist|lyrics by|words by|written by|composed by|composer|composition|"
    r"music by|produced by|producer|arranged by|arranger|mixed by|mastered by|recorded by)"
    r"\s*[:：]", re.I)
CREDIT_ROLE = re.compile(
    r"(词|曲|编|录音|混音|母带|和声|合声|吉他|贝斯|鼓|弦|键盘|钢琴|制作|监制|策划|统筹|企划|出品|发行|版权|配唱|人声|"
    r"lyricist|lyrics by|composer|composed|arranger|arranged|producer|produced|mixed|mixing|mastered|mastering|recorded|recording|engineer)",
    re.I)
MIDDOT_NOISE = re.compile(r"\s*[·•]\s+.*$")
PAREN_NOISE = re.compile(r"\s*[\(\[].*?[\)\]]")
PAREN_GROUP = re.compile(r"[\(\[]([^\)\]]*)[\)\]]")
FEAT_NOISE = re.compile(r"\s+(feat\.?|ft\.?)\s+.*$", re.I)
NON_WORD = re.compile(r"[^\w\s]+", re.U)
MULTI_SPACE = re.compile(r"\s+")
SPEAKER_LABEL = re.compile(r"^[^:：]{1,40}[:：]$")
VOCALIZATIONS = {
    "oh", "ohh", "ooh", "oooh", "ah", "ahh", "aah", "uh", "uhh", "mm", "mmm",
    "hmm", "la", "na", "da", "yeah", "yeh", "yea", "ya", "woah", "whoa", "woo",
    "ooo", "hey", "ay", "ayy", "eh", "ha", "huh", "no",
}


# ---------------------------------------------------------------- helpers

def clean_track_text(text):
    s = PAREN_NOISE.sub("", text or "")
    s = FEAT_NOISE.sub("", s)
    return s.strip()


def strip_source_suffix(text):
    return MIDDOT_NOISE.sub("", text or "").strip()


def preserve_version_title(text):
    """Keep version-defining parentheticals (Remix, Acoustic, Live...), drop
    the rest (feat., official video...), so providers can match the release."""
    def repl(m):
        return m.group(0) if KEEP_QUALIFIER.search(m.group(1)) else " "
    s = PAREN_GROUP.sub(repl, text or "")
    s = FEAT_NOISE.sub("", s)
    return MULTI_SPACE.sub(" ", s).strip()


def version_markers(*texts):
    found = set()
    for text in texts:
        for hit in VERSION_WORD.findall(text or ""):
            found.add(hit.lower())
    return found


def result_version_conflict(result, raw_title, raw_album):
    """True when the fetched lyric sheet is labelled as a different recording."""
    wanted = version_markers(raw_title, raw_album)
    labels = [result.get("metaTitle") or "", result.get("metaAlbum") or ""]
    for line in (result.get("lines") or [])[:6]:
        text = (line.text or "").strip()
        if text.startswith("(") and text.endswith(")"):
            labels.append(text)
    return bool(version_markers(*labels) - wanted)


def result_runs_past_track(result, duration_ms):
    """True when the lyric sheet clearly belongs to a longer edit of the song."""
    if duration_ms <= 60000:
        return False
    end = 0
    for line in result.get("lines") or []:
        end = max(end, line.end or 0)
        for word in line.words:
            end = max(end, word.end)
        for word in line.bg_words:
            end = max(end, word.end)
    return end > duration_ms + LYRIC_TAIL_SLACK_MS


def normalize_key(text):
    lower = NON_WORD.sub(" ", (text or "").lower())
    return MULTI_SPACE.sub(" ", lower).strip()


def split_lines(raw):
    return raw.replace("\r\n", "\n").replace("\r", "\n").split("\n")


def parse_time(minutes, seconds, frac):
    ms = 0
    if frac:
        if len(frac) == 1:
            ms = int(frac) * 100
        elif len(frac) == 2:
            ms = int(frac) * 10
        else:
            ms = int(frac[:3])
    return int(minutes) * 60000 + int(seconds) * 1000 + ms


class Word:
    __slots__ = ("start", "end", "so", "eo")

    def __init__(self, start, end, so, eo):
        self.start, self.end, self.so, self.eo = start, end, so, eo

    def to_json(self):
        return {"s": self.start, "e": self.end, "so": self.so, "eo": self.eo}


class Line:
    __slots__ = ("t", "end", "agent", "text", "bg", "bg_start", "bg_end",
                 "words", "bg_words", "side", "response")

    def __init__(self, t=0, end=0, agent=None, text="", bg=None,
                 bg_start=0, bg_end=0, words=None, bg_words=None):
        self.t, self.end, self.agent, self.text, self.bg = t, end, agent, text, bg
        self.bg_start, self.bg_end = bg_start, bg_end
        self.words = words or []
        self.bg_words = bg_words or []
        self.side = 0
        self.response = False

    def clone(self):
        copy = Line(self.t, self.end, self.agent, self.text, self.bg,
                    self.bg_start, self.bg_end, list(self.words),
                    list(self.bg_words))
        copy.side, copy.response = self.side, self.response
        return copy

    def to_json(self):
        return {
            "t": self.t, "end": self.end, "agent": self.agent,
            "text": self.text, "bg": self.bg,
            "bgStart": self.bg_start, "bgEnd": self.bg_end,
            "words": [w.to_json() for w in self.words],
            "bgWords": [w.to_json() for w in self.bg_words],
            "side": self.side, "response": self.response,
        }


def clamp(v, lo, hi):
    return lo if v < lo else hi if v > hi else v


# ---------------------------------------------------------------- parsers

def parse_lrc(raw):
    parsed = []
    if not raw:
        return parsed
    offset = 0
    for raw_line in split_lines(raw):
        line = raw_line.strip()
        if not line:
            continue
        m = OFFSET_TAG.match(line)
        if m:
            try:
                offset = int(m.group(1))
            except ValueError:
                offset = 0
            continue
        tags = list(TIME_TAG.finditer(line))
        if not tags:
            continue
        last = tags[-1]
        body = line[last.end():].strip()

        background = None
        bgm = BG_BRACKET.search(body)
        if bgm:
            background = bgm.group(1).strip() or None
            body = BG_BRACKET.sub("", body).strip()

        agent = None
        vm = VOICE_PREFIX.match(body)
        if vm:
            agent, body = vm.group(1), vm.group(2).strip()

        body, raw_words = extract_words(body, offset)
        body = body.strip()
        if not body and not background:
            continue

        for tag in tags:
            ts = max(0, parse_time(tag.group(1), tag.group(2), tag.group(3)) - offset)
            line_words = []
            for i, w in enumerate(raw_words):
                if w.end > w.start:
                    end = w.end
                elif i + 1 < len(raw_words) and raw_words[i + 1].start > w.start:
                    end = raw_words[i + 1].start
                else:
                    end = w.start + 450
                so, eo = clamp(w.so, 0, len(body)), clamp(w.eo, 0, len(body))
                if eo > so:
                    line_words.append(Word(w.start, end, so, eo))
            end_ts = ts
            for w in line_words:
                end_ts = max(end_ts, w.end)
            parsed.append(Line(
                t=ts, end=end_ts, agent=agent,
                text=body if body else (background or ""),
                bg=background, bg_start=ts, bg_end=ts, words=line_words))
    parsed.sort(key=lambda x: x.t)
    return parsed


def extract_words(raw_body, offset):
    matches = list(WORD_TAG.finditer(raw_body))
    if not matches:
        return raw_body, []

    text, raw_words = [], []
    cursor = 0
    if matches[0].start() > 0:
        text.append(raw_body[:matches[0].start()])
        cursor = matches[0].start()

    for i, tag in enumerate(matches):
        start_ts = max(0, parse_time(tag.group(1), tag.group(2), tag.group(3)) - offset)
        seg_start = tag.end()
        seg_end = matches[i + 1].start() if i + 1 < len(matches) else len(raw_body)
        cursor = seg_end
        if seg_start >= seg_end:
            continue
        segment = raw_body[seg_start:seg_end]
        end_ts = 0
        if i + 1 < len(matches):
            nxt = matches[i + 1]
            end_ts = max(start_ts, parse_time(nxt.group(1), nxt.group(2), nxt.group(3)) - offset)

        leading = len(segment) - len(segment.lstrip())
        if leading >= len(segment):
            text.append(segment)
            continue
        text.append(segment[:leading])
        trimmed = segment[leading:]
        trailing = len(trimmed.rstrip())
        core = trimmed[:trailing]
        start_offset = sum(len(x) for x in text)
        text.append(core)
        end_offset = start_offset + len(core)
        text.append(trimmed[trailing:])
        if end_offset > start_offset:
            raw_words.append(Word(start_ts, end_ts, start_offset, end_offset))

    if cursor < len(raw_body):
        text.append(raw_body[cursor:])
    return "".join(text), raw_words


def parse_yrc(raw):
    output = []
    if not raw or not raw.strip():
        return output
    for raw_line in split_lines(raw):
        line = raw_line.strip()
        header = YRC_HEADER.match(line)
        if not header:
            continue
        line_start = int(header.group(1))
        line_dur = int(header.group(2) or 0)
        line_end = line_start + max(0, line_dur)
        body = line[header.end():]

        chunks, raw_words = [], []
        tokens = list(YRC_WORD.finditer(body))
        if not tokens:
            chunks.append(body)
        else:
            for tok in tokens:
                word_start = int(tok.group(1))
                word_dur = int(tok.group(2) or 0)
                chunk = tok.group(3)
                if not chunk:
                    continue
                start_offset = sum(len(x) for x in chunks)
                chunks.append(chunk)
                if not chunk.strip():
                    continue
                leading = len(chunk) - len(chunk.lstrip())
                trailing = len(chunk) - len(chunk.rstrip())
                end = max(word_start + word_dur, word_start + 80)
                raw_words.append(Word(word_start, end, start_offset + leading,
                                      start_offset + len(chunk) - trailing))

        full = "".join(chunks)
        leading = len(full) - len(full.lstrip())
        line_text = full.strip()
        if not line_text:
            continue
        words = []
        for w in raw_words:
            so, eo = clamp(w.so - leading, 0, len(line_text)), clamp(w.eo - leading, 0, len(line_text))
            if eo > so:
                words.append(Word(w.start, w.end, so, eo))

        split = split_trailing_background(line_text, words)
        if split:
            split.t = line_start
            split.end = max(line_end, split.end)
            output.append(split)
        else:
            words_end = line_end
            for w in words:
                words_end = max(words_end, w.end)
            output.append(Line(t=line_start, end=words_end, text=line_text,
                               words=words, bg_start=line_start, bg_end=line_start))
    output.sort(key=lambda x: x.t)
    return output


def split_trailing_background(line_text, words):
    if not line_text.endswith(")"):
        return None
    open_idx, end = -1, len(line_text)
    while end > 0 and line_text[end - 1] == ")":
        open_pos = line_text.rfind("(", 0, end - 1)
        if open_pos < 0 or line_text.find(")", open_pos, end - 1) >= 0:
            break
        open_idx = open_pos
        end = open_pos
        while end > 0 and line_text[end - 1].isspace():
            end -= 1
    if open_idx <= 1:
        return None
    main_part = line_text[:open_idx].rstrip()
    if not main_part:
        return None

    bg_chars, mapping = [], {}
    for i in range(open_idx, len(line_text)):
        c = line_text[i]
        if c in "()":
            mapping[i] = len(bg_chars)
            continue
        if c.isspace():
            mapping[i] = len(bg_chars)
            if bg_chars and bg_chars[-1] != " ":
                bg_chars.append(" ")
            continue
        mapping[i] = len(bg_chars)
        bg_chars.append(c)
    mapping[len(line_text)] = len(bg_chars)
    bg_raw = "".join(bg_chars).rstrip()
    if not bg_raw:
        return None

    main_words = [w for w in words if w.eo <= len(main_part)]
    bg_words = []
    for w in words:
        if w.so < open_idx:
            continue
        s = clamp(mapping.get(clamp(w.so, 0, len(line_text)), len(bg_raw)), 0, len(bg_raw))
        e = clamp(mapping.get(clamp(w.eo, 0, len(line_text)), len(bg_raw)), 0, len(bg_raw))
        while e > s and bg_raw[e - 1] == " ":
            e -= 1
        if e > s:
            bg_words.append(Word(w.start, w.end, s, e))

    bg_formatted = bg_raw[0].upper() + bg_raw[1:] if bg_raw[0].islower() else bg_raw
    if bg_words:
        bg_start = min(w.start for w in bg_words)
    else:
        bg_start = main_words[-1].end if main_words else 0
    bg_end = bg_start
    for w in bg_words:
        bg_end = max(bg_end, w.end)

    return Line(
        t=main_words[0].start if main_words else bg_start, end=bg_end,
        text=main_part, bg=bg_formatted, bg_start=bg_start, bg_end=bg_end,
        words=main_words, bg_words=bg_words)


def parse_any(raw):
    if not raw or not raw.strip():
        return []
    lines = parse_lrc(raw)
    if lines:
        return lines
    return parse_plain(raw)


def parse_plain(raw):
    result = []
    index = 0
    for raw_line in split_lines(raw):
        text = raw_line.strip()
        if not text:
            continue
        ts = index * 4000
        result.append(Line(t=ts, end=ts, text=text, bg_start=ts, bg_end=ts))
        index += 1
    return result


# ---------------------------------------------------------------- cleanup

def is_speaker_label(text):
    if not SPEAKER_LABEL.match(text):
        return False
    if text.endswith("：") or "/" in text:
        return True
    return len(text.split()) <= 2


def is_title_header(text, title, norm_title):
    if not norm_title:
        return False
    if " - " in text and normalize_key(text).startswith(norm_title):
        return True
    if not text.lower().startswith(title.lower()):
        return False
    rest = text[len(title):].lstrip()
    return rest.startswith(("(", "（", "-"))


def clean_lyrics(lines, title):
    if not lines:
        return lines
    norm_title = normalize_key(title)
    kept = []
    for i, line in enumerate(lines):
        text = (line.text or "").strip()
        if CREDIT_LINE.match(text):
            continue
        if is_speaker_label(text):
            continue
        if not kept and i < 3 and is_title_header(text, title, norm_title):
            continue
        kept.append(line)
    if len(kept) == 1 and "纯音乐" in kept[0].text:
        return []
    return kept


def compact_whitespace(text):
    return "".join(c for c in text if not c.isspace())


def restore_yrc_spaces(yrc_lines, lrc_lines):
    if not yrc_lines or not lrc_lines:
        return yrc_lines
    result = []
    for line in yrc_lines:
        spaced = None
        if line.bg is None:
            compact = compact_whitespace(line.text)
            best_diff = 1 << 60
            for cand in lrc_lines:
                diff = abs(cand.t - line.t)
                if diff > 2000 or diff >= best_diff:
                    continue
                if compact_whitespace(cand.text) != compact:
                    continue
                spaced = MULTI_SPACE.sub(" ", cand.text).strip()
                best_diff = diff
        if not spaced or spaced == line.text:
            result.append(line)
            continue
        mapping = []
        j = 0
        for c in line.text:
            if c.isspace():
                mapping.append(-1)
                continue
            while j < len(spaced) and spaced[j].isspace():
                j += 1
            mapping.append(j if j < len(spaced) else len(spaced) - 1)
            j += 1
        copy = line.clone()
        copy.text = spaced
        copy.words = []
        for w in line.words:
            s = w.so
            while s < len(line.text) and mapping[s] < 0:
                s += 1
            e = w.eo - 1
            while e >= 0 and mapping[e] < 0:
                e -= 1
            if s >= len(line.text) or e < 0 or mapping[e] < mapping[s]:
                continue
            copy.words.append(Word(w.start, w.end, mapping[s], mapping[e] + 1))
        result.append(copy)
    return result


def has_word_timing(lines):
    return any(line.words or line.bg_words for line in lines)


def is_response(main, background):
    main_words = set(words_of(main))
    content = echoed = 0
    for w in words_of(background):
        if w in VOCALIZATIONS:
            continue
        content += 1
        if w in main_words:
            echoed += 1
    return content > 0 and echoed * 2 < content


def words_of(text):
    out, cur = [], []
    for ch in (text or "").lower() + " ":
        if ch.isalnum() or ch in "'’":
            cur.append("'" if ch == "’" else ch)
        elif cur:
            out.append("".join(cur))
            cur = []
    return out


def assign_sides(lines):
    # Apple Music keeps a single lyric column. Provider agent tags (v1/v2...)
    # mark whole sung sections rather than line-by-line call-and-response, so
    # using them for alternating left/right columns misplaces ordinary tracks
    # with a featured verse. Deliberately never classify as a duet layout.
    return False


# ---------------------------------------------------------------- providers

def http_get(url, ua=UA_DEFAULT, referer=None, timeout=TIMEOUT, headers=None):
    hdr = {"User-Agent": ua}
    if headers:
        hdr.update(headers)
    req = urllib.request.Request(url, headers=hdr)
    if referer:
        req.add_header("Referer", referer)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        try:
            return e.code, e.read().decode("utf-8", "replace")
        except Exception:
            return e.code, ""
    except Exception:
        return 0, ""


def get_json(url, ua=UA_DEFAULT, referer=None, timeout=TIMEOUT, headers=None):
    status, body = http_get(url, ua, referer, timeout, headers)
    if status < 200 or status >= 300 or not body:
        return None
    try:
        return json.loads(body)
    except ValueError:
        return None


def build_syllable_text(syllables, background):
    words, raw = [], []
    text = []
    for s in syllables:
        chunk = s.get("text") or ""
        if not chunk:
            continue
        if background and text and not text[-1].isspace() and not chunk[0].isspace() and chunk[0] == "(":
            text.append(" ")
        start_off = sum(len(x) for x in text)
        text.append(chunk)
        if not chunk.strip():
            continue
        leading = len(chunk) - len(chunk.lstrip())
        trailing = len(chunk) - len(chunk.rstrip())
        start = int(s.get("time") or 0)
        end = max(start + int(s.get("duration") or 0), start + 80)
        raw.append(Word(start, end, start_off + leading, start_off + len(chunk) - trailing))

    full = "".join(text)
    lead = len(full) - len(full.lstrip())
    out = full.strip()
    if background and len(out) >= 2 and out[0] == "(" and out[-1] == ")":
        out = out[1:-1]
        inner_lead = len(out) - len(out.lstrip())
        out = out.strip()
        lead += 1 + inner_lead
    if not out:
        return "", words
    if background and out[0].islower():
        out = out[0].upper() + out[1:]
    for w in raw:
        s = clamp(w.so - lead, 0, len(out))
        e = clamp(w.eo - lead, 0, len(out))
        if e > s:
            words.append(Word(w.start, w.end, s, e))
    return out, words


def fetch_lyricsplus(title, artist, album, duration_ms):
    if not artist:
        return None
    query = "title=" + urllib.parse.quote(title)
    query += "&artist=" + urllib.parse.quote(artist)
    if album:
        query += "&album=" + urllib.parse.quote(album)
    if duration_ms > 1000:
        query += "&duration=" + str(round(duration_ms / 1000.0, 3))

    for server in PLUS_SERVERS:
        status, body = http_get(server + "/v2/lyrics/get?" + query, UA_DEFAULT,
                                None, PLUS_TIMEOUT)
        if status == 200 and body.lstrip().startswith("{"):
            try:
                return parse_lyricsplus(json.loads(body), title)
            except ValueError:
                return None
        if status == 404 and body.lstrip().startswith("{"):
            return None
    return None


def parse_lyricsplus(root, title):
    if not isinstance(root, dict) or not isinstance(root.get("lyrics"), list):
        return None
    plain = str(root.get("type", "")).lower() == "none"
    lines = []
    any_timed = False

    for item in root["lyrics"]:
        if not isinstance(item, dict):
            continue
        line_start = int(item.get("time") or 0)
        line_end = line_start + max(0, int(item.get("duration") or 0))
        if line_start > 0:
            any_timed = True
        singer = None
        element = item.get("element")
        if isinstance(element, dict):
            singer = (element.get("singer") or "").strip() or None

        main_syl, bg_syl = [], []
        syllabus = item.get("syllabus")
        if not plain and isinstance(syllabus, list):
            for s in syllabus:
                if not isinstance(s, dict):
                    continue
                (bg_syl if s.get("isBackground") is True else main_syl).append(s)

        if not main_syl and not bg_syl:
            text = str(item.get("text") or "").strip()
            if not text:
                continue
            line = Line(t=line_start, end=line_end, text=text)
        else:
            text, words = build_syllable_text(main_syl, False)
            bg_text, bg_words = build_syllable_text(bg_syl, True)
            if not text:
                if not bg_text:
                    continue
                text, words, bg_text, bg_words = bg_text, bg_words, "", []
            words_end = line_end
            for w in words:
                words_end = max(words_end, w.end)
            bg_start = bg_end = line_start
            if bg_words:
                bg_start = min(w.start for w in bg_words)
                bg_end = max(w.end for w in bg_words)
            line = Line(
                t=min(line_start, words[0].start) if words else line_start,
                end=max(words_end, bg_end), text=text, bg=bg_text or None,
                bg_start=bg_start, bg_end=bg_end, words=words, bg_words=bg_words)
            if not bg_text:
                split = split_trailing_background(text, words)
                if split:
                    split.t = line.t
                    split.end = max(line.end, split.end)
                    line = split

        line.agent = singer
        lines.append(line)

    agents = {}
    metadata = root.get("metadata")
    if isinstance(metadata, dict) and isinstance(metadata.get("agents"), dict):
        for key, value in metadata["agents"].items():
            if not isinstance(value, dict):
                continue
            alias = value.get("alias") or key
            agents[alias] = {
                "name": value.get("name") or "",
                "group": str(value.get("type", "")).lower() == "group" or alias == "v1000",
            }

    # Drop leading credit agents ("混音工程" etc. mis-tagged as singers).
    drop = set()
    seen = set()
    for i, line in enumerate(lines):
        if line.agent is None:
            if i < 3:
                continue
            break
        info = agents.get(line.agent)
        if line.agent in seen or not info or not CREDIT_ROLE.search(info["name"]):
            break
        seen.add(line.agent)
        drop.add(i)
    if drop:
        lines = [line for i, line in enumerate(lines) if i not in drop]

    title_key = normalize_key(title)
    lines = clean_lyrics(lines, title)
    for line in lines:
        info = agents.get(line.agent) if line.agent else None
        if info and info["group"]:
            line.agent = None
    if not lines:
        return None

    synced = (not plain) and any_timed
    if not synced:
        for line in lines:
            line.words, line.bg_words = [], []
    else:
        lines.sort(key=lambda x: x.t)
    meta_title = ""
    meta_album = ""
    if isinstance(metadata, dict):
        meta_title = str(metadata.get("title") or "")
        meta_album = str(metadata.get("album") or "")
    return {"lines": lines, "synced": synced,
            "wordTiming": synced and has_word_timing(lines),
            "metaTitle": meta_title, "metaAlbum": meta_album}


def extract_lrclib(obj):
    synced = obj.get("syncedLyrics") or ""
    if synced.strip():
        parsed = parse_lrc(synced)
        if parsed:
            return {"lines": parsed, "synced": True,
                    "wordTiming": has_word_timing(parsed),
                    "metaTitle": obj.get("trackName") or "",
                    "metaAlbum": obj.get("albumName") or ""}
    plain = obj.get("plainLyrics") or ""
    if plain.strip():
        parsed = parse_any(plain)
        if parsed:
            return {"lines": parsed, "synced": False, "wordTiming": False,
                    "metaTitle": obj.get("trackName") or "",
                    "metaAlbum": obj.get("albumName") or ""}
    return None


def fetch_lrclib(title, artist, album, duration_ms):
    if artist:
        q = "track_name=" + urllib.parse.quote(title)
        q += "&artist_name=" + urllib.parse.quote(artist)
        if album:
            q += "&album_name=" + urllib.parse.quote(album)
        if duration_ms > 1000:
            q += "&duration=" + str(int(duration_ms / 1000))
        obj = get_json("https://lrclib.net/api/get?" + q)
        if isinstance(obj, dict):
            direct = extract_lrclib(obj)
            if direct:
                return direct

    search = ("track_name=" + urllib.parse.quote(title) +
              "&artist_name=" + urllib.parse.quote(artist)) if artist \
        else "q=" + urllib.parse.quote(title)
    data = get_json("https://lrclib.net/api/search?" + search)
    if not isinstance(data, list):
        return None
    best = None
    best_key = None
    for obj in data:
        if not isinstance(obj, dict):
            continue
        cand_artist = obj.get("artistName") or ""
        cand_title = obj.get("trackName") or ""
        if not candidate_match(artist, title, cand_artist, cand_title):
            continue
        if version_markers(cand_title, obj.get("albumName") or "") - version_markers(title, album):
            continue
        parsed = extract_lrclib(obj)
        if not parsed:
            continue
        try:
            dur_ms = int(float(obj.get("duration") or 0) * 1000)
        except (TypeError, ValueError):
            dur_ms = 0
        diff = abs(duration_ms - dur_ms) \
            if duration_ms > 1000 and dur_ms > 0 else MAX_DURATION_DIFF_MS
        if duration_ms > 1000 and dur_ms > 0 and diff > MAX_DURATION_DIFF_MS:
            continue
        score = (0 if parsed["synced"] else 1, diff)
        if best_key is None or score < best_key:
            best_key = score
            best = parsed
        if score == (0, 0):
            break
    return best


def candidate_match(expected_artist, expected_title, cand_artist, cand_title):
    exp_title = normalize_key(clean_track_text(expected_title))
    got_title = normalize_key(clean_track_text(cand_title or ""))
    if not exp_title or not got_title:
        return False
    if exp_title not in got_title and got_title not in exp_title:
        return False
    exp_artist = normalize_key(clean_track_text(expected_artist))
    if not exp_artist:
        return True
    got_artist = normalize_key(clean_track_text(cand_artist or ""))
    return bool(got_artist) and (exp_artist in got_artist or got_artist in exp_artist)


def rank_candidates(candidates, title, artist, duration_ms):
    exp_title = normalize_key(title)
    wanted = version_markers(title)
    scored = []
    for index, cand in enumerate(candidates):
        if not candidate_match(artist, title, " ".join(cand["artists"]), cand["title"]):
            continue
        if version_markers(cand["title"], cand.get("full") or "",
                           cand.get("album") or "") - wanted:
            continue
        dur_diff = abs(duration_ms - cand["duration"]) \
            if duration_ms > 1000 and cand["duration"] > 1000 else 0
        if dur_diff > MAX_DURATION_DIFF_MS:
            continue
        exact = normalize_key(clean_track_text(cand["title"])) == exp_title
        variant = 2000 if normalize_key(cand["full"]) != normalize_key(cand["title"]) else 0
        scored.append((dur_diff + variant + (0 if exact else 5000), index, cand))
    scored.sort(key=lambda x: (x[0], x[1]))
    return [c for _, _, c in scored[:MAX_CANDIDATES]]


def fetch_netease(title, artist, duration_ms):
    term = title if not artist else title + " " + artist
    data = get_json("https://music.163.com/api/search/get?s=" +
                    urllib.parse.quote(term) + "&type=1&limit=10&offset=0",
                    UA_BROWSER, NETEASE_REFERER)
    if not isinstance(data, dict):
        return None
    result = data.get("result")
    songs = result.get("songs") if isinstance(result, dict) else None
    if not isinstance(songs, list):
        return None

    candidates = []
    for song in songs:
        if not isinstance(song, dict):
            continue
        names = [a.get("name", "") for a in song.get("artists", [])
                 if isinstance(a, dict)]
        song_title = song.get("name") or ""
        candidates.append({
            "id": str(song.get("id") or ""), "title": song_title,
            "full": song_title, "artists": names,
            "album": (song.get("album") or {}).get("name") or "",
            "duration": int(song.get("duration") or 0),
        })

    for cand in rank_candidates(candidates, title, artist, duration_ms):
        data = get_json("https://music.163.com/api/song/lyric/v1?id=" + cand["id"] +
                        "&cp=false&lv=-1&kv=-1&tv=-1&rv=-1&yv=-1&ytv=-1&yrv=-1",
                        UA_BROWSER, NETEASE_REFERER)
        if not isinstance(data, dict):
            continue
        yrc = (data.get("yrc") or {}).get("lyric") or ""
        lrc = (data.get("lrc") or {}).get("lyric") or ""
        if yrc.strip():
            yrc_lines = parse_yrc(yrc)
            if lrc.strip():
                yrc_lines = restore_yrc_spaces(yrc_lines, parse_lrc(lrc))
            parsed = clean_lyrics(yrc_lines, title)
            if parsed:
                return {"lines": parsed, "synced": True,
                        "wordTiming": has_word_timing(parsed),
                        "metaTitle": cand["title"], "metaAlbum": cand.get("album") or ""}
        if lrc.strip():
            parsed = clean_lyrics(parse_any(lrc), title)
            if parsed:
                return {"lines": parsed, "synced": bool(parse_lrc(lrc)),
                        "wordTiming": has_word_timing(parsed),
                        "metaTitle": cand["title"], "metaAlbum": cand.get("album") or ""}
    return None


def fetch_qqmusic(title, artist, duration_ms):
    term = title if not artist else title + " " + artist
    data = get_json("https://c.y.qq.com/soso/fcgi-bin/client_search_cp?w=" +
                    urllib.parse.quote(term) + "&format=json&p=1&n=10&cr=1&new_json=1",
                    UA_BROWSER, QQ_REFERER)
    if not isinstance(data, dict):
        return None
    song_block = (data.get("data") or {}).get("song") or {}
    listing = song_block.get("list")
    if not isinstance(listing, list):
        return None

    candidates = []
    for s in listing:
        if not isinstance(s, dict):
            continue
        mid = s.get("mid") or ""
        if not mid:
            continue
        names = [a.get("name", "") for a in s.get("singer", [])
                 if isinstance(a, dict)]
        name = s.get("name") or ""
        full = s.get("title") or name
        candidates.append({
            "id": mid, "title": name, "full": full, "artists": names,
            "album": (s.get("album") or {}).get("name") or "",
            "duration": int(s.get("interval") or 0) * 1000,
        })

    for cand in rank_candidates(candidates, title, artist, duration_ms):
        data = get_json("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=" +
                        urllib.parse.quote(cand["id"]) +
                        "&format=json&nobase64=1&g_tk=5381&inCharset=utf8&outCharset=utf-8"
                        "&platform=yqq.json&needNewCode=0",
                        UA_BROWSER, QQ_REFERER)
        if not isinstance(data, dict):
            continue
        if int(data.get("code", -1)) != 0:
            continue
        raw = html.unescape(data.get("lyric") or "")
        if not raw.strip():
            continue
        parsed = clean_lyrics(parse_any(raw), title)
        if not parsed:
            continue
        return {"lines": parsed, "synced": bool(parse_lrc(raw)),
                "wordTiming": has_word_timing(parsed),
                "metaTitle": full or name, "metaAlbum": cand.get("album") or ""}
    return None


# ---------------------------------------------------------------- Apple Music
# Apple's lyrics API needs a MusicKit developer token (a JWT). Without one the
# provider stays inert and the normal provider fallback is used. Supply it via
# the settings UI / config file, the APPLE_MUSIC_TOKEN env var or a token file
# (see apple_credentials()).
APPLE_TOKEN_FILES = (
    "~/.config/diffuse/apple-music-token",
    # Pond's shell keeps the token beside its own settings too.
    "~/.config/pond-interface/apple-music-token",
)
# Settings files written by the two shells that embed this fetcher.
APPLE_SETTINGS_FILES = (
    "diffuse/config.json",
    "pond-interface/diffuse.json",
)
APPLE_API = "https://amp-api.music.apple.com/v1/catalog"


def apple_settings_token():
    base = os.environ.get("XDG_CONFIG_HOME", "").strip()
    if not base:
        base = os.path.join(os.path.expanduser("~"), ".config")
    for rel in APPLE_SETTINGS_FILES:
        try:
            with open(os.path.join(base, rel), "r", encoding="utf-8") as f:
                data = json.load(f)
        except (OSError, ValueError):
            continue
        token = str(data.get("appleMusicToken") or "").strip()
        if token:
            return token
    return ""


def apple_credentials():
    token = os.environ.get("APPLE_MUSIC_TOKEN", "").strip()
    if not token:
        token = apple_settings_token()
    if not token:
        for path in APPLE_TOKEN_FILES:
            try:
                with open(os.path.expanduser(path), "r", encoding="utf-8") as f:
                    token = f.read().strip()
            except OSError:
                continue
            if token:
                break
    storefront = os.environ.get("APPLE_MUSIC_STOREFRONT", "us").strip() or "us"
    return token, storefront


def _local(tag):
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""


def _attr(el, name):
    for key, value in el.attrib.items():
        if _local(key) == name:
            return value
    return None


def parse_ttml_time(value):
    if value is None:
        return None
    text = str(value).strip()
    if not text:
        return None
    try:
        if ":" in text:
            seconds = 0.0
            for part in text.split(":"):
                seconds = seconds * 60 + float(part)
            return int(round(seconds * 1000))
        return int(round(float(text) * 1000))
    except ValueError:
        return None


def parse_ttml(raw):
    """Apple Music TTML -> [Line]. <p> gives line timing; word-level <span>
    timing becomes per-word sweep offsets into the line text."""
    try:
        root = ET.fromstring(raw)
    except ET.ParseError:
        return []
    lines = []
    for p in root.iter():
        if _local(p.tag) != "p":
            continue
        begin = parse_ttml_time(_attr(p, "begin"))
        if begin is None:
            continue
        end = parse_ttml_time(_attr(p, "end"))
        buf, spans = [], []

        def walk(el):
            if el.text:
                buf.append(el.text)
            for child in el:
                tag = _local(child.tag)
                if tag == "span":
                    start = sum(len(x) for x in buf)
                    content = "".join(child.itertext())
                    spans.append((start, start + len(content),
                                  parse_ttml_time(_attr(child, "begin")),
                                  parse_ttml_time(_attr(child, "end"))))
                    buf.append(content)
                elif tag == "br":
                    buf.append(" ")
                else:
                    walk(child)
                if child.tail:
                    buf.append(child.tail)

        walk(p)
        full = "".join(buf)
        lead = len(full) - len(full.lstrip())
        text = full.strip()
        if not text:
            continue
        words = []
        for so, eo, wb, we in spans:
            so2 = clamp(so - lead, 0, len(text))
            eo2 = clamp(eo - lead, 0, len(text))
            if eo2 <= so2 or wb is None:
                continue
            wend = we if (we is not None and we > wb) else wb + 80
            words.append(Word(wb, wend, so2, eo2))
        lines.append(Line(
            t=begin,
            end=(end if end and end > begin else begin + 80),
            agent=_attr(p, "agent"),
            text=text,
            words=words))
    return lines


def fetch_applemusic(title, artist, album, duration_ms):
    token, storefront = apple_credentials()
    if not token:
        return None
    headers = {
        "Authorization": "Bearer " + token,
        "Origin": "https://music.apple.com",
        "Referer": "https://music.apple.com/",
    }
    term = title if not artist else title + " " + artist
    search = ("%s/%s/search?term=%s&types=songs&limit=12"
              % (APPLE_API, storefront, urllib.parse.quote(term)))
    obj = get_json(search, UA_BROWSER, headers=headers)
    if not isinstance(obj, dict):
        return None
    data = (((obj.get("results") or {}).get("songs") or {}).get("data")) or []
    candidates = []
    for song in data:
        if not isinstance(song, dict):
            continue
        attrs = song.get("attributes") or {}
        sid = song.get("id")
        if not sid:
            continue
        name = attrs.get("name") or ""
        candidates.append({
            "id": sid, "title": name, "full": name,
            "artists": [attrs.get("artistName") or ""],
            "album": attrs.get("albumName") or "",
            "duration": int(attrs.get("durationInMillis") or 0),
        })
    for cand in rank_candidates(candidates, title, artist, duration_ms):
        lyric_url = ("%s/%s/songs/%s/lyrics"
                     % (APPLE_API, storefront, urllib.parse.quote(cand["id"])))
        payload = get_json(lyric_url, UA_BROWSER, headers=headers)
        if not isinstance(payload, dict):
            continue
        entries = payload.get("data") or []
        if not entries:
            continue
        ttml = ((entries[0] or {}).get("attributes") or {}).get("ttml") or ""
        if not ttml.strip():
            continue
        parsed = clean_lyrics(parse_ttml(ttml), title)
        if not parsed:
            continue
        return {"lines": parsed, "synced": True,
                "wordTiming": has_word_timing(parsed),
                "metaTitle": cand["title"], "metaAlbum": cand.get("album") or ""}
    return None


# ---------------------------------------------------------------- Cider
# Cider (Apple Music) serves the lyrics of whatever it is playing through its
# local REST API on 127.0.0.1:10767. Every call needs an apptoken obtained once
# through Cider's consent dialog; it is kept in ~/.config/diffuse/cider-token.
# Docs: https://taproom.cider.sh/docs/api
CIDER_BASE = "http://127.0.0.1:10767"
CIDER_APP_NAME = "Diffuse"
CIDER_SCOPES = ("lyrics", "playback")
CIDER_AUTH_TIMEOUT = 130  # Cider waits up to 2 min for the user
CIDER_NOW_PLAYING_TIMEOUT = 3
CIDER_LYRICS_TIMEOUT = 20  # Cider walks its providers on a cold fetch


def cider_token_path():
    base = os.environ.get("XDG_CONFIG_HOME", "").strip()
    if not base:
        base = os.path.join(os.path.expanduser("~"), ".config")
    return os.path.join(base, "diffuse", "cider-token")


def cider_token():
    try:
        with open(cider_token_path(), "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def cider_store_token(token):
    path = cider_token_path()
    try:
        if not token:
            if os.path.exists(path):
                os.remove(path)
            return
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(token)
        os.chmod(path, 0o600)
    except OSError:
        pass


def cider_request(method, path, body=None, token=None, timeout=8):
    headers = {}
    if body is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["apptoken"] = token
    data = body.encode("utf-8") if body is not None else None
    req = urllib.request.Request(CIDER_BASE + path, data=data,
                                 headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        try:
            return e.code, e.read().decode("utf-8", "replace")
        except Exception:
            return e.code, ""
    except Exception:
        return 0, ""


def cider_error_code(body):
    try:
        obj = json.loads(body) if body else None
    except ValueError:
        return ""
    error = obj.get("error") if isinstance(obj, dict) else None
    if isinstance(error, str):
        return error
    if isinstance(error, dict):
        return str(error.get("code") or "")
    return ""


def cider_ensure_token(allow_prompt):
    """Existing token, or Cider's consent dialog once when this provider is the
    preferred one. The token is never printed or logged. A denial is remembered
    until the next boot so it is not re-asked for every track."""
    token = cider_token()
    if token or not allow_prompt or cider_prompt_suppressed():
        return token
    body = json.dumps({"app_name": CIDER_APP_NAME, "scopes": list(CIDER_SCOPES)})
    status, payload = cider_request("POST", "/api/v2/auth/request", body,
                                    timeout=CIDER_AUTH_TIMEOUT)
    if status < 200 or status >= 300:
        # Cider not running (0) or a dialog already open (busy): retry next time.
        if status != 0 and cider_error_code(payload) != "AUTH_REQUEST_BUSY":
            cider_mark_denied()
        return ""
    try:
        obj = json.loads(payload)
    except ValueError:
        obj = None
    data = obj.get("data") if isinstance(obj, dict) else None
    token = str((data or {}).get("token") or "").strip()
    if not token:
        cider_mark_denied()
        return ""
    cider_store_token(token)
    cider_clear_denied()
    return token


def cider_boot_id():
    try:
        with open("/proc/sys/kernel/random/boot_id", "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def cider_denied_path():
    return os.path.join(os.path.dirname(cider_token_path()), "cider-auth-denied")


def cider_prompt_suppressed():
    boot = cider_boot_id()
    try:
        with open(cider_denied_path(), "r", encoding="utf-8") as f:
            return bool(boot) and f.read().strip() == boot
    except OSError:
        return False


def cider_mark_denied():
    try:
        os.makedirs(os.path.dirname(cider_token_path()), exist_ok=True)
        with open(cider_denied_path(), "w", encoding="utf-8") as f:
            f.write(cider_boot_id())
    except OSError:
        pass


def cider_clear_denied():
    try:
        os.remove(cider_denied_path())
    except OSError:
        pass


def cider_get(path, token, timeout):
    status, body = cider_request("GET", path, token=token, timeout=timeout)
    if status == 403 and cider_error_code(body) == "UNAUTHORIZED_APP_TOKEN":
        # Revoked or Cider was reset: forget it so the next lookup asks again.
        cider_store_token("")
        return 0, ""
    return status, body


def is_cider_source(source):
    return "cider" in (source or "").lower()


def cider_same_title(expected, actual):
    a = normalize_key(clean_track_text(expected))
    b = normalize_key(clean_track_text(actual))
    return bool(a and b and (a == b or a in b or b in a))


def fetch_cider(title, source, allow_prompt):
    if not is_cider_source(source):
        return None
    token = cider_ensure_token(allow_prompt)
    if not token:
        return None
    status, body = cider_get("/api/v2/playback/now-playing", token,
                             CIDER_NOW_PLAYING_TIMEOUT)
    if status < 200 or status >= 300:
        return None
    try:
        np = json.loads(body)
    except ValueError:
        return None
    data = np.get("data") if isinstance(np, dict) else None
    if not isinstance(data, dict):
        return None
    if title and not cider_same_title(title, str(data.get("name") or "")):
        # The track changed between the player update and this call; retry next time.
        return None
    play = data.get("playParams")
    play = play if isinstance(play, dict) else {}
    song_id = str(play.get("catalogId") or play.get("id") or "").strip()
    if not song_id:
        return None
    status, body = cider_get("/api/v2/lyrics/" + urllib.parse.quote(song_id, safe="")
                             + "?words=true", token, CIDER_LYRICS_TIMEOUT)
    if status < 200 or status >= 300:
        return None
    try:
        obj = json.loads(body)
    except ValueError:
        return None
    data = obj.get("data") if isinstance(obj, dict) else None
    if not isinstance(data, dict):
        return None
    return parse_cider(data, title)


def cider_seconds(obj, name):
    value = obj.get(name)
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0
    return int(round(value * 1000))


def map_cider_words(item, text):
    """Locates each word token in the line text, in order. Any token that cannot
    be found drops word timing for the line."""
    words = []
    raw = item.get("words")
    if not isinstance(raw, list):
        return words
    cursor = 0
    for w in raw:
        if not isinstance(w, dict):
            continue
        token = str(w.get("text") or "").strip()
        if not token:
            continue
        at = text.find(token, cursor)
        if at < 0:
            return []
        start = cider_seconds(w, "start")
        end = max(cider_seconds(w, "end"), start + 80)
        words.append(Word(start, end, at, at + len(token)))
        cursor = at + len(token)
    return words


def strip_background_parens(text, words):
    """'(yes)' -> 'Yes', with word offsets moved onto the stripped text."""
    t = text
    lead = 0
    if len(text) >= 2 and text[0] == "(" and text[-1] == ")":
        inner = text[1:-1]
        lead = 1 + (len(inner) - len(inner.lstrip()))
        t = inner.strip()
    if not t:
        return ""
    if t[0].islower():
        t = t[0].upper() + t[1:]
    kept = []
    for w in words:
        so = clamp(w.so - lead, 0, len(t))
        eo = clamp(w.eo - lead, 0, len(t))
        if eo > so:
            kept.append(Word(w.start, w.end, so, eo))
    words[:] = kept
    return t


def find_background_host(lines, start, end):
    """The latest main line whose time span overlaps the background vocal."""
    for line in reversed(lines[-3:]):
        if start < line.end + 500 and end > line.t:
            return line
    return None


def append_background(host, text, words, start, end):
    if not host.bg:
        host.bg = text
        host.bg_words = list(words)
        host.bg_start = start
        host.bg_end = end
    else:
        shift = len(host.bg) + 1
        host.bg += " " + text
        host.bg_words.extend(
            Word(w.start, w.end, w.so + shift, w.eo + shift) for w in words)
        host.bg_start = min(host.bg_start, start)
        host.bg_end = max(host.bg_end, end)
    host.end = max(host.end, end)


def assign_duet_sides(lines):
    """Put secondary-voice runs on the opposite side only for real exchanges.

    Cider tags a featured artist's spoken bookends ("Young Money", "Nicki
    Minaj", "Justin") as isDuet, and single ad-libs between lead lines too.
    Stranding those alone on the far side reads as misalignment, so a run of
    duet lines takes the opposite side only when lead lines bound it on both
    sides and it is at least two lines long; otherwise it stays primary.
    """
    n = len(lines)
    i = 0
    while i < n:
        if lines[i].agent != "duet":
            i += 1
            continue
        j = i
        while j + 1 < n and lines[j + 1].agent == "duet":
            j += 1
        bounded = i > 0 and j + 1 < n
        if bounded and j > i:
            for k in range(i, j + 1):
                lines[k].side = 1
        i = j + 1


def parse_cider(data, title):
    """Cider's payload: lines[] = { start, end, text, empty, isDuet,
    isBackground, words[] } with seconds. Background lines become the
    background row of the line they overlap; duet lines go to the second side."""
    raw_lines = data.get("lines")
    if not isinstance(raw_lines, list):
        return None
    source = data.get("source")
    timing = source.get("timingType") if isinstance(source, dict) else ""
    plain = str(timing or "").lower() == "none"

    lines = []
    any_timed = any_duet = any_main = False
    for item in raw_lines:
        if not isinstance(item, dict) or item.get("empty"):
            continue
        text = str(item.get("text") or "").strip()
        if not text:
            continue
        start = cider_seconds(item, "start")
        end = max(start, cider_seconds(item, "end"))
        if start > 0:
            any_timed = True
        words = [] if plain else map_cider_words(item, text)
        is_duet = bool(item.get("isDuet"))

        if item.get("isBackground"):
            bg_text = strip_background_parens(text, words)
            if not bg_text:
                continue
            host = find_background_host(lines, start, end)
            if host is not None:
                append_background(host, bg_text, words, start, end)
                continue
            text = bg_text  # no main line to ride on: show it on its own
        elif is_duet:
            any_duet = True
        else:
            any_main = True

        lines.append(Line(t=start, end=end,
                          agent="duet" if is_duet else "main",
                          text=text, words=words))

    # Only a song with both voices is a duet; otherwise leave lines without a singer.
    if not (any_duet and any_main):
        for line in lines:
            line.agent = None

    lines = clean_lyrics(lines, title)
    if not lines:
        return None
    synced = (not plain) and any_timed
    if not synced:
        for line in lines:
            line.words = []
            line.bg_words = []
    else:
        lines.sort(key=lambda line: line.t)

    duet = synced and any_duet and any_main
    if duet:
        assign_duet_sides(lines)
        # If nothing ended up on the opposite side (e.g. the only flagged lines
        # were a leading intro run), render it as a normal single column.
        duet = any(line.side == 1 for line in lines)
    return {"lines": lines, "synced": synced,
            "wordTiming": synced and has_word_timing(lines), "duet": duet}


# ---------------------------------------------------------------- cache

def cache_path():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    return os.path.join(base, "diffuse", "lyrics-cache.json")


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


# ---------------------------------------------------------------- main

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--title", default="")
    parser.add_argument("--artist", default="")
    parser.add_argument("--album", default="")
    parser.add_argument("--duration", type=int, default=0)
    parser.add_argument("--provider", default="lyricsplus")
    parser.add_argument("--source", default="")
    parser.add_argument("--track-key", default="")
    args = parser.parse_args()

    title = clean_track_text(args.title)
    # Providers see the release qualifier (Remix/Acoustic/Live) so the lyric
    # sheet can be matched to the right recording, while comparisons still use
    # the stripped title.
    query_title = preserve_version_title(args.title) or title
    artist = clean_track_text(strip_source_suffix(args.artist))
    album = clean_track_text(args.album)
    provider = args.provider if args.provider in PROVIDERS else "lyricsplus"
    from_cider = is_cider_source(args.source)
    # Echoed back so the caller can drop stale results after a track change.
    # The caller passes its own raw key (before feat./parenthetical cleanup).
    track_key = args.track_key or "|".join((
        clean_track_text(args.title),
        clean_track_text(args.artist),
        clean_track_text(args.album)))

    empty = {"provider": "", "synced": False, "wordTiming": False,
             "duet": False, "lines": [], "trackKey": track_key}
    if not title:
        print(json.dumps(empty))
        return

    key = "v%d|%s|%s|%s|%s|%s" % (CACHE_SCHEMA, provider,
                                   normalize_key(artist), normalize_key(query_title),
                                   normalize_key(album), "cider" if from_cider else "")
    cache = load_cache()
    if key in cache:
        cached = dict(cache[key])
        cached["trackKey"] = track_key
        print(json.dumps(cached, ensure_ascii=False))
        return

    order = [provider] + [p for p in PROVIDERS if p != provider]
    # Cider only answers for tracks Cider is playing; drop it from other players.
    if not from_cider:
        order = [p for p in order if p != "cider"]
    fallback_plain = None
    chosen = None
    for name in order:
        try:
            if name == "cider":
                result = fetch_cider(args.title, args.source, provider == "cider")
            elif name == "lyricsplus":
                result = fetch_lyricsplus(query_title, artist, album, args.duration)
            elif name == "lrclib":
                result = fetch_lrclib(query_title, artist, album, args.duration)
            elif name == "netease":
                result = fetch_netease(query_title, artist, args.duration)
            elif name == "qqmusic":
                result = fetch_qqmusic(query_title, artist, args.duration)
            else:
                result = fetch_applemusic(query_title, artist, album, args.duration)
        except Exception:
            result = None
        if not result or not result["lines"]:
            continue
        # Cider returns the sheet for the exact song it is playing, so release
        # and duration checks do not apply to it.
        if name != "cider":
            # Reject sheets that belong to another release (acoustic/live cut) or
            # to a longer edit: their timings cannot line up with this playback.
            if result_version_conflict(result, args.title, args.album):
                continue
            if result_runs_past_track(result, args.duration):
                continue
        result["provider"] = name
        if result["synced"]:
            chosen = result
            break
        if fallback_plain is None:
            fallback_plain = result

    result = chosen or fallback_plain
    if not result:
        print(json.dumps(empty))
        return

    lines = result["lines"]
    duet = bool(result.get("duet")) or assign_sides(lines)
    output = {
        "provider": result["provider"],
        "synced": result["synced"],
        "wordTiming": result.get("wordTiming", False),
        "duet": duet,
        "lines": [line.to_json() for line in lines],
    }

    cache[key] = output
    while len(cache) > MAX_CACHE_ENTRIES:
        cache.pop(next(iter(cache)))
    save_cache(cache)
    payload = dict(output)
    payload["trackKey"] = track_key
    print(json.dumps(payload, ensure_ascii=False))


if __name__ == "__main__":
    main()
