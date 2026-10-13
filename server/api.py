"""HTTP API for the cloud pass: POST /v1/window with the cut-out delivery window."""
import hmac
import tempfile

from fastapi import FastAPI, File, Form, Header, HTTPException, UploadFile


def make_api(get_pass, api_key):
    api = FastAPI(title="movx cloud")

    @api.get("/v1/health")
    def health():
        return {"ok": True}

    @api.post("/v1/window")
    def window(video: UploadFile = File(...), skip: int = Form(...), count: int = Form(...),
               x_movx_key: str = Header("")):
        if not hmac.compare_digest(x_movx_key, api_key):
            raise HTTPException(401, "bad key")
        if not (0 <= skip < 2000 and 10 <= count <= 600):
            raise HTTPException(400, "bad window")
        with tempfile.NamedTemporaryFile(suffix=".mp4") as f:
            while chunk := video.file.read(1 << 20):
                f.write(chunk)
            f.flush()
            return get_pass().run(f.name, skip, count)

    return api
