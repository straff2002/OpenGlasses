#!/usr/bin/env python3
"""Downloads the Core ML speech models the bench loads, at pinned revisions, and checks every file.

    python3 Scripts/speech-engine-bench/fetch-models.py <out-dir> [--list]

About 1.57 GB from huggingface.co (FluidInference). Only the files the bench loads are fetched; the
repositories hold several gigabytes of other builds.
"""
import concurrent.futures, hashlib, json, os, sys, urllib.request

MODELS = {
    "parakeet-tdt-0.6b-v3-coreml": ("7dd20fe6b1797d35f5e3307e8b1732d9a178edfe", (
        "Preprocessor.mlmodelc/", "Encoder.mlmodelc/", "Decoder.mlmodelc/", "JointDecisionv3.mlmodelc/", "parakeet_vocab.json")),
    "parakeet-ultra-coreml": ("95eaa59a39d4394f047a4dc5cce480388a60d1b6", (
        "Preprocessor.mlmodelc/", "Encoder.mlmodelc/", "Decoder.mlmodelc/", "JointDecisionv3.mlmodelc/", "parakeet_vocab.json")),
    "parakeet-realtime-eou-120m-coreml": ("40a23f4c0b333aa17ad8c0f2ea47ec2347f2f355", tuple(
        f"{c}/{f}" for c in ("160ms", "320ms") for f in ("streaming_encoder.mlmodelc/", "decoder.mlmodelc/", "joint_decision.mlmodelc/", "vocab.json"))),
}
HOST = "https://huggingface.co"


def digest(path, f):
    """The hash the hub lists: SHA-256 for large files, a git blob hash for small ones."""
    if "lfs" in f:
        h = hashlib.sha256()
    else:
        h = hashlib.sha1(b"blob %d\0" % f["size"])
    with open(path, "rb") as s:
        while block := s.read(1 << 20):
            h.update(block)
    return h.hexdigest() == (f["lfs"]["oid"] if "lfs" in f else f["oid"])


def fetch(job):
    out, repo, rev, f = job
    path = os.path.join(out, repo, f["path"])
    if os.path.exists(path) and os.path.getsize(path) == f["size"] and digest(path, f):
        return f["path"] + " (already here)"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with urllib.request.urlopen(f"{HOST}/FluidInference/{repo}/resolve/{rev}/{f['path']}", timeout=60) as r, open(path + ".part", "wb") as w:
        while block := r.read(1 << 20):
            w.write(block)
    if not digest(path + ".part", f):
        raise SystemExit(f"hash mismatch: {repo}/{f['path']}")
    os.replace(path + ".part", path)
    return f["path"]


def main():
    out, jobs = sys.argv[1], []
    for repo, (rev, wanted) in MODELS.items():
        with urllib.request.urlopen(f"{HOST}/api/models/FluidInference/{repo}/tree/{rev}?recursive=true", timeout=60) as r:
            files = [f for f in json.load(r) if f["type"] == "file" and f["path"].startswith(wanted)]
        print(f"{repo}: {len(files)} files, {sum(f['size'] for f in files) / 1e6:.0f} MB")
        jobs += [(out, repo, rev, f) for f in files]
    if "--list" in sys.argv:
        return
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for done in pool.map(fetch, jobs):
            print(done, flush=True)


if __name__ == "__main__":
    main()
