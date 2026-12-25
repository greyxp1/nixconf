#!/usr/bin/env python3
"""Minimal CLIP + OCR photo search service for Veil.

Watches a mirrored media directory, indexes new/changed files into SQLite,
and serves Immich-compatible /api/search/smart and /api/search/metadata
endpoints for Veil's SearchProvider.
"""

from __future__ import annotations

import argparse
import hmac
import json
import logging
import os
import queue
import sqlite3
import subprocess
import tempfile
import threading
import time
from functools import cached_property
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageOps
from rapidocr_onnxruntime import RapidOCR
from tokenizers import Tokenizer
from watchdog.events import FileSystemEventHandler
from watchdog.observers import Observer

try:
    import pillow_heif
    pillow_heif.register_heif_opener()
except Exception:
    pass

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("photo-search")

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".heic", ".heif", ".gif", ".bmp", ".tiff", ".tif", ".avif"}
VIDEO_EXTS = {".mp4", ".mov", ".m4v", ".mkv", ".webm", ".3gp", ".avi"}
MEDIA_EXTS = IMAGE_EXTS | VIDEO_EXTS

MEAN = np.array([0.48145466, 0.4578275, 0.40821073], dtype=np.float32).reshape(3, 1, 1)
STD = np.array([0.26862954, 0.26130258, 0.27577711], dtype=np.float32).reshape(3, 1, 1)
CLIP_SIZE = 224
OCR_MAX_DIM = 1600

# CLIP scores mean little by themselves, since some photos score high for any text. A photo only matches a search that
# describes it about as well as the best of these.
COMMON = (
    "person,woman,man,face,hand,child,group of people,clothes,shoe,bed,room,kitchen,table,chair,sofa,window,door,"
    "street,building,house,car,bus,bicycle,road,tree,flower,grass,forest,mountain,beach,ocean,sky,sunset,snow,food,"
    "drink,fruit,cake,dog,bird,horse,fish,insect,phone,laptop,screen,keyboard,screenshot,chat,website,document,"
    "receipt,sign,book,map,logo,drawing,cartoon,meme,video game,toy,tool,machine,art,night,abstract pattern"
).split(",")
MATCH_TOLERANCE = 0.005


def is_media(path: Path) -> bool:
    parts = path.parts
    if any(p.startswith(".") for p in parts):
        return False
    return path.suffix.lower() in MEDIA_EXTS


def preprocess_clip(img: Image.Image) -> np.ndarray:
    img = ImageOps.exif_transpose(img).convert("RGB")
    w, h = img.size
    if w < h:
        nw, nh = CLIP_SIZE, int(round(h * CLIP_SIZE / w))
    else:
        nw, nh = int(round(w * CLIP_SIZE / h)), CLIP_SIZE
    img = img.resize((nw, nh), Image.Resampling.BICUBIC)
    left = (nw - CLIP_SIZE) // 2
    top = (nh - CLIP_SIZE) // 2
    img = img.crop((left, top, left + CLIP_SIZE, top + CLIP_SIZE))
    arr = np.asarray(img, dtype=np.float32) / 255.0
    arr = np.transpose(arr, (2, 0, 1))
    arr = (arr - MEAN) / STD
    return np.expand_dims(arr, 0)


def load_image(path: Path) -> Image.Image | None:
    ext = path.suffix.lower()
    if ext in IMAGE_EXTS:
        with Image.open(path) as im:
            im.load()
            return im.copy()
    if ext in VIDEO_EXTS:
        with tempfile.NamedTemporaryFile(suffix=".jpg", delete=False) as tf:
            tmp = tf.name
        try:
            res = subprocess.run(
                ["ffmpeg", "-v", "error", "-y", "-i", str(path), "-frames:v", "1", "-q:v", "4", tmp],
                timeout=20,
                capture_output=True,
            )
            if res.returncode == 0 and os.path.getsize(tmp) > 0:
                with Image.open(tmp) as im:
                    im.load()
                    return im.copy()
        except Exception as e:
            log.warning("video frame extract failed for %s: %s", path, e)
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    return None


class Models:
    def __init__(self, model_dir: Path, threads: int = 2) -> None:
        self.model_dir = model_dir
        self.threads = threads
        self._lock = threading.Lock()
        self._text_sess: ort.InferenceSession | None = None
        self._tokenizer: Tokenizer | None = None
        self._vis_sess: ort.InferenceSession | None = None
        self._ocr: RapidOCR | None = None

    def _opts(self) -> ort.SessionOptions:
        opts = ort.SessionOptions()
        opts.intra_op_num_threads = self.threads
        opts.inter_op_num_threads = 1
        return opts

    @cached_property
    def common(self) -> np.ndarray:
        return np.stack([self.encode_text(text) for text in COMMON])

    def encode_text(self, query: str) -> np.ndarray:
        with self._lock:
            if self._text_sess is None:
                tdir = self.model_dir / "textual"
                self._tokenizer = Tokenizer.from_file(str(tdir / "tokenizer.json"))
                self._tokenizer.enable_truncation(max_length=77)
                self._tokenizer.enable_padding(length=77, pad_id=49407)
                self._text_sess = ort.InferenceSession(
                    str(tdir / "model.onnx"), sess_options=self._opts(), providers=["CPUExecutionProvider"]
                )
            enc = self._tokenizer.encode(f"a photo of {query.lower()}")
            inputs = {}
            for inp in self._text_sess.get_inputs():
                dtype = np.int32 if "int32" in inp.type else np.int64
                if "mask" in inp.name:
                    inputs[inp.name] = np.array([enc.attention_mask], dtype=dtype)
                else:
                    inputs[inp.name] = np.array([enc.ids], dtype=dtype)
            out = self._text_sess.run(None, inputs)[0][0].astype(np.float32)
            norm = np.linalg.norm(out)
            return out / norm if norm > 0 else out

    def encode_image(self, img: Image.Image) -> np.ndarray:
        arr = preprocess_clip(img)
        with self._lock:
            if self._vis_sess is None:
                self._vis_sess = ort.InferenceSession(
                    str(self.model_dir / "visual" / "model.onnx"),
                    sess_options=self._opts(),
                    providers=["CPUExecutionProvider"],
                )
            inp_name = self._vis_sess.get_inputs()[0].name
            out = self._vis_sess.run(None, {inp_name: arr})[0][0].astype(np.float32)
            norm = np.linalg.norm(out)
            return out / norm if norm > 0 else out

    def run_ocr(self, img: Image.Image) -> str:
        w, h = img.size
        if max(w, h) > OCR_MAX_DIM:
            scale = OCR_MAX_DIM / max(w, h)
            img = img.resize((int(w * scale), int(h * scale)), Image.Resampling.BILINEAR)
        rgb = np.asarray(img.convert("RGB"))
        with self._lock:
            if self._ocr is None:
                self._ocr = RapidOCR(intra_op_num_threads=self.threads, inter_op_num_threads=1)
            result, _ = self._ocr(rgb)
        if not result:
            return ""
        return " ".join(str(item[1]) for item in result if len(item) >= 2 and item[1]).strip()


class Index:
    def __init__(self, db_path: Path, media_root: Path) -> None:
        self.db_path = db_path
        self.media_root = media_root
        self._lock = threading.RLock()
        self.conn = sqlite3.connect(str(db_path), check_same_thread=False)
        self.conn.execute("PRAGMA journal_mode=WAL")
        self.conn.execute("PRAGMA synchronous=NORMAL")
        self.conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS media (
                path TEXT PRIMARY KEY,
                mtime INTEGER NOT NULL,
                size INTEGER NOT NULL,
                embedding BLOB,
                ocr TEXT NOT NULL DEFAULT '',
                ocr_done INTEGER NOT NULL DEFAULT 0
            );
            CREATE VIRTUAL TABLE IF NOT EXISTS media_fts USING fts5(
                path UNINDEXED,
                ocr,
                tokenize='unicode61 remove_diacritics 2'
            );
            """
        )
        self.conn.commit()
        self._paths: list[str] = []
        self._matrix: np.ndarray = np.empty((0, 512), dtype=np.float32)
        self._dirty = True

    def _reload_matrix(self) -> None:
        rows = self.conn.execute("SELECT path, embedding FROM media WHERE embedding IS NOT NULL").fetchall()
        self._paths = [r[0] for r in rows]
        if rows:
            mat = np.vstack([np.frombuffer(r[1], dtype=np.float32) for r in rows])
            norms = np.linalg.norm(mat, axis=1, keepdims=True)
            norms[norms == 0] = 1.0
            self._matrix = mat / norms
        else:
            self._matrix = np.empty((0, 512), dtype=np.float32)
        self._dirty = False

    def get_state(self, path: str) -> tuple[int, int, bool, bool] | None:
        with self._lock:
            row = self.conn.execute(
                "SELECT mtime, size, embedding IS NOT NULL, ocr_done FROM media WHERE path = ?", (path,)
            ).fetchone()
            return (row[0], row[1], bool(row[2]), bool(row[3])) if row else None

    def upsert(self, path: str, mtime: int, size: int, embedding: np.ndarray | None, ocr: str | None, ocr_done: bool) -> None:
        emb_blob = embedding.astype(np.float32).tobytes() if embedding is not None else None
        with self._lock:
            cur = self.conn.execute("SELECT embedding, ocr, ocr_done FROM media WHERE path = ?", (path,)).fetchone()
            if cur is not None:
                if emb_blob is None:
                    emb_blob = cur[0]
                if ocr is None:
                    ocr = cur[1]
                ocr_done = ocr_done or bool(cur[2])
            ocr_text = ocr or ""
            self.conn.execute(
                "INSERT OR REPLACE INTO media(path, mtime, size, embedding, ocr, ocr_done) VALUES (?, ?, ?, ?, ?, ?)",
                (path, mtime, size, emb_blob, ocr_text, 1 if ocr_done else 0),
            )
            self.conn.execute("DELETE FROM media_fts WHERE path = ?", (path,))
            if ocr_text:
                self.conn.execute("INSERT INTO media_fts(path, ocr) VALUES (?, ?)", (path, ocr_text))
            self.conn.commit()
            if embedding is not None:
                self._dirty = True

    def delete(self, path: str) -> None:
        with self._lock:
            self.conn.execute("DELETE FROM media WHERE path = ?", (path,))
            self.conn.execute("DELETE FROM media_fts WHERE path = ?", (path,))
            self.conn.commit()
            self._dirty = True

    def prune_missing(self, existing: set[str]) -> int:
        with self._lock:
            stored = [r[0] for r in self.conn.execute("SELECT path FROM media").fetchall()]
            removed = 0
            for p in stored:
                if p not in existing:
                    self.conn.execute("DELETE FROM media WHERE path = ?", (p,))
                    self.conn.execute("DELETE FROM media_fts WHERE path = ?", (p,))
                    removed += 1
            if removed:
                self.conn.commit()
                self._dirty = True
            return removed

    def search_smart(self, query_vec: np.ndarray, common: np.ndarray, size: int) -> list[str]:
        with self._lock:
            if self._dirty:
                self._reload_matrix()
            if len(self._paths) == 0:
                return []
            scores = self._matrix @ query_vec
            k = min(size, len(self._paths))
            top_idx = np.argpartition(-scores, k - 1)[:k]
            top_idx = top_idx[np.argsort(-scores[top_idx])]
            needed = (self._matrix[top_idx] @ common.T).max(axis=1) - MATCH_TOLERANCE
            return [self._paths[i] for i in top_idx[scores[top_idx] >= needed]]

    def search_ocr(self, text: str, size: int) -> list[str]:
        terms = [t.replace('"', "") for t in text.split() if t.strip()]
        if not terms:
            return []
        fts_query = " AND ".join(f'"{t}"*' for t in terms)
        with self._lock:
            try:
                rows = self.conn.execute(
                    "SELECT path FROM media_fts WHERE media_fts MATCH ? ORDER BY rank LIMIT ?",
                    (fts_query, size),
                ).fetchall()
                if rows:
                    return [r[0] for r in rows]
            except sqlite3.OperationalError:
                pass
            rows = self.conn.execute(
                "SELECT path FROM media WHERE ocr LIKE ? LIMIT ?",
                (f"%{text}%", size),
            ).fetchall()
            return [r[0] for r in rows]


class Indexer:
    def __init__(self, media_root: Path, index: Index, models: Models) -> None:
        self.media_root = media_root
        self.index = index
        self.models = models
        self.q: queue.Queue[Path] = queue.Queue()
        self._stop = threading.Event()

    def enqueue(self, path: Path) -> None:
        if is_media(path):
            self.q.put(path)

    def scan_all(self) -> None:
        existing: set[str] = set()
        todo: list[Path] = []
        for dirpath, dirnames, filenames in os.walk(self.media_root):
            dirnames[:] = [d for d in dirnames if not d.startswith(".")]
            for fn in filenames:
                if fn.startswith("."):
                    continue
                p = Path(dirpath) / fn
                if not is_media(p):
                    continue
                sp = str(p)
                existing.add(sp)
                try:
                    st = p.stat()
                except OSError:
                    continue
                state = self.index.get_state(sp)
                if state is None or state[0] != int(st.st_mtime) or state[1] != st.st_size or not state[2] or not state[3]:
                    todo.append(p)
        removed = self.index.prune_missing(existing)
        log.info("scan complete: total=%d todo=%d removed=%d", len(existing), len(todo), removed)
        for p in todo:
            self.q.put(p)

    def _process(self, path: Path) -> None:
        sp = str(path)
        if not path.exists():
            self.index.delete(sp)
            return
        try:
            st = path.stat()
        except OSError:
            return
        mtime, size = int(st.st_mtime), st.st_size
        state = self.index.get_state(sp)
        same_file = state is not None and state[0] == mtime and state[1] == size
        need_clip = not (same_file and state[2])
        need_ocr = not (same_file and state[3])
        if not need_clip and not need_ocr:
            return
        img = load_image(path)
        if img is None:
            # Mark as done so unreadable/corrupt files don't loop forever.
            self.index.upsert(sp, mtime, size, None, "", True)
            return
        emb = None
        ocr = None
        if need_clip:
            try:
                emb = self.models.encode_image(img)
            except Exception as e:
                log.warning("CLIP failed for %s: %s", sp, e)
        if need_ocr:
            if path.suffix.lower() in IMAGE_EXTS:
                try:
                    ocr = self.models.run_ocr(img)
                except Exception as e:
                    log.warning("OCR failed for %s: %s", sp, e)
                    ocr = ""
            else:
                ocr = ""
        self.index.upsert(sp, mtime, size, emb, ocr, True)

    def run(self) -> None:
        self.scan_all()
        done = 0
        while not self._stop.is_set():
            try:
                p = self.q.get(timeout=1.0)
            except queue.Empty:
                continue
            self._process(p)
            done += 1
            if done % 100 == 0:
                log.info("indexed %d items (queue=%d)", done, self.q.qsize())


class Watcher(FileSystemEventHandler):
    def __init__(self, indexer: Indexer, index: Index) -> None:
        self.indexer = indexer
        self.index = index

    def on_created(self, event) -> None:
        if not event.is_directory:
            self.indexer.enqueue(Path(event.src_path))

    def on_modified(self, event) -> None:
        if not event.is_directory:
            self.indexer.enqueue(Path(event.src_path))

    def on_deleted(self, event) -> None:
        if not event.is_directory:
            self.index.delete(event.src_path)

    def on_moved(self, event) -> None:
        if not event.is_directory:
            self.index.delete(event.src_path)
            self.indexer.enqueue(Path(event.dest_path))


def make_handler(index: Index, models: Models, api_key: str):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args) -> None:
            pass

        def _send_json(self, status: int, payload: dict) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            if self.path == "/api/server/ping":
                self._send_json(200, {"res": "pong"})
            else:
                self._send_json(404, {"error": "not found"})

        def do_POST(self) -> None:
            got_key = self.headers.get("x-api-key", "")
            if not hmac.compare_digest(got_key, api_key):
                self._send_json(401, {"error": "unauthorized"})
                return
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            try:
                req = json.loads(raw.decode("utf-8"))
            except Exception:
                self._send_json(400, {"error": "bad json"})
                return
            size = int(req.get("size", 50))
            if self.path == "/api/search/smart":
                query = str(req.get("query", "")).strip()
                if not query:
                    paths = []
                else:
                    vec = models.encode_text(query)
                    paths = index.search_smart(vec, models.common, size)
                self._send_json(200, {"assets": {"items": [{"originalPath": p} for p in paths]}})
            elif self.path == "/api/search/metadata":
                ocr_obj = (req.get("filter") or {}).get("ocr") or {}
                text = str(ocr_obj.get("matches", "")).strip()
                paths = index.search_ocr(text, size) if text else []
                self._send_json(200, {"assets": {"items": [{"originalPath": p} for p in paths]}})
            else:
                self._send_json(404, {"error": "not found"})

    return Handler


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--media-dir", type=Path, required=True)
    ap.add_argument("--state-dir", type=Path, required=True)
    ap.add_argument("--model-dir", type=Path, required=True)
    ap.add_argument("--api-key-file", type=Path, required=True)
    ap.add_argument("--port", type=int, default=2283)
    ap.add_argument("--threads", type=int, default=2)
    args = ap.parse_args()

    args.state_dir.mkdir(parents=True, exist_ok=True)
    api_key = args.api_key_file.read_text().strip()
    models = Models(args.model_dir, threads=args.threads)
    index = Index(args.state_dir / "index.db", args.media_root if hasattr(args, "media_root") else args.media_dir)
    indexer = Indexer(args.media_dir, index, models)

    observer = Observer()
    observer.schedule(Watcher(indexer, index), str(args.media_dir), recursive=True)
    observer.start()

    worker = threading.Thread(target=indexer.run, daemon=True)
    worker.start()

    # Warm the text encoder so the first search from Veil stays within its 2s timeout.
    threading.Thread(target=lambda: models.common, daemon=True).start()

    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(index, models, api_key))
    log.info("listening on 127.0.0.1:%d", args.port)
    try:
        server.serve_forever()
    finally:
        observer.stop()
        observer.join()


if __name__ == "__main__":
    main()
