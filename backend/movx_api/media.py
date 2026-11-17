"""Delivery-window frames, stored as JPEG files: <media>/deliveries/<id>/00000.jpg ..."""

import io
import re
import shutil
import zipfile
from pathlib import Path

from .config import get_settings

_NAME = re.compile(r"^(\d{5})\.jpe?g$")
_JPEG = b"\xff\xd8\xff"


class BadUpload(ValueError):
    pass


def _dir(delivery_id: str) -> Path:
    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", delivery_id) or delivery_id in {".", ".."}:
        raise BadUpload("bad delivery id")
    return get_settings().media_dir / "deliveries" / delivery_id


def store_frames(delivery_id: str, zip_bytes: bytes, expected: int) -> int:
    """Unpacks a zip of 00000.jpg ... files. Only JPEGs with the expected names are kept."""
    try:
        zf = zipfile.ZipFile(io.BytesIO(zip_bytes))
    except zipfile.BadZipFile as e:
        raise BadUpload("frames must be a zip file") from e
    limit = get_settings().max_frames_upload_mb << 20
    frames = {}
    total = 0
    for info in zf.infolist():
        m = _NAME.match(Path(info.filename).name)
        if info.is_dir() or not m:
            continue
        i = int(m.group(1))
        if i >= expected:
            raise BadUpload(f"frame {i} is outside the delivery window")
        total += info.file_size
        if total > limit:
            raise BadUpload("frames are too large")
        data = zf.read(info)
        if not data.startswith(_JPEG):
            raise BadUpload(f"{info.filename} is not a JPEG")
        frames[i] = data
    if not frames:
        raise BadUpload("no frames in the zip")
    d = _dir(delivery_id)
    tmp = d.with_name(d.name + ".tmp")
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    for i, data in frames.items():
        (tmp / f"{i:05d}.jpg").write_bytes(data)
    shutil.rmtree(d, ignore_errors=True)
    tmp.rename(d)
    return len(frames)


def frame_path(delivery_id: str, index: int) -> Path | None:
    p = _dir(delivery_id) / f"{index:05d}.jpg"
    return p if p.is_file() else None


def delete_frames(delivery_id: str) -> None:
    try:
        shutil.rmtree(_dir(delivery_id), ignore_errors=True)
    except BadUpload:
        pass
