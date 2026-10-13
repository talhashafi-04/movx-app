"""movx cloud pass 2 on Modal (GPU). Deploy:

    pip install modal && modal setup          # once, logs in to your Modal account
    modal secret create movx-api MOVX_API_KEY=<pick a long random string>
    modal deploy server/modal_app.py           # prints the https://...modal.run URL

Build the app with that URL and key and it shows a "Cloud GPU" option:
    flutter build apk --release --dart-define=MOVX_CLOUD_URL=<url> --dart-define=MOVX_CLOUD_KEY=<key>
"""
import os
from pathlib import Path

import modal

HERE = Path(__file__).parent
image = (
    modal.Image.debian_slim(python_version="3.12")
    .apt_install("libgl1", "libglib2.0-0")
    .pip_install("ultralytics==8.4.175", "av==19.0.1", "fastapi[standard]==0.143.0", "numpy==2.5.2",
                 "opencv-python-headless==5.0.0.93")
    # bake the weights into the image so a cold start doesn't download them
    .run_commands("python -c \"from ultralytics import YOLO; YOLO('yolo26x-pose.pt')\" && mv yolo26x-pose.pt /root/")
    .add_local_file(HERE / "movx_pipeline.py", "/root/movx_pipeline.py")
    .add_local_file(HERE / "gpu_pass.py", "/root/gpu_pass.py")
    .add_local_file(HERE / "api.py", "/root/api.py")
    .add_local_file(HERE.parent / "app/android/app/src/main/assets/models/tcn.bin", "/root/tcn.bin")
)
app = modal.App("movx-cloud", image=image)


@app.cls(gpu="T4", secrets=[modal.Secret.from_name("movx-api")], scaledown_window=120, timeout=600)
class Movx:
    @modal.enter()
    def load(self):
        from gpu_pass import GpuPass
        self.gpu = GpuPass("/root/yolo26x-pose.pt", "/root/tcn.bin", device=0)

    @modal.asgi_app()
    def web(self):
        from api import make_api
        return make_api(lambda: self.gpu, os.environ["MOVX_API_KEY"])

