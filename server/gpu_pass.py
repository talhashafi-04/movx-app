"""Pass 2 on a GPU: YOLO26x pose at 1280 px (as in training) on the delivery window, then the TCN.

The phone runs pass 1 itself, cuts the delivery window out of the clip without re-encoding
(it starts at the keyframe before the window), and uploads only that. It tells us how many
decoded frames to skip before the window starts and how many frames the window has.
"""
import time

import av
import numpy as np

from movx_pipeline import MIN_ARM_CONF, R_ELBOW, R_SHOULDER, R_WRIST, Tcn, features

IMGSZ = 1280
CONF, IOU = 0.25, 0.7


class GpuPass:
    def __init__(self, weights, tcn_path, device=None):
        from ultralytics import YOLO
        self.model = YOLO(weights)
        self.tcn = Tcn(tcn_path)
        self.device = device

    def frames(self, path, skip, count):
        """Upright RGB frames [skip, skip + count) of the uploaded window, in presentation order."""
        out = []
        with av.open(str(path)) as c:
            s = c.streams.video[0]
            s.thread_type = "AUTO"
            for i, f in enumerate(c.decode(s)):
                if i < skip:
                    continue
                img = f.to_ndarray(format="rgb24")
                rot = int(getattr(f, "rotation", 0) or 0) % 360   # counter-clockwise degrees, as PyAV reports it
                if rot:
                    img = np.ascontiguousarray(np.rot90(img, k=rot // 90))
                out.append(img)
                if len(out) == count:
                    break
        return out

    def run(self, path, skip, count, batch=16):
        t0 = time.time()
        imgs = self.frames(path, skip, count)
        if not imgs:
            raise ValueError("no frames in the uploaded window")
        t1 = time.time()
        kpts = np.full((len(imgs), 17, 3), np.nan, np.float32)
        for b in range(0, len(imgs), batch):
            # ultralytics wants BGR numpy arrays
            res = self.model.predict([im[..., ::-1] for im in imgs[b:b + batch]], imgsz=IMGSZ, conf=CONF, iou=IOU,
                                     device=self.device, verbose=False)
            for j, r in enumerate(res):
                if r.keypoints is None or len(r.boxes) == 0:
                    continue
                xyxy = r.boxes.xyxy.cpu().numpy()
                big = int(((xyxy[:, 2] - xyxy[:, 0]) * (xyxy[:, 3] - xyxy[:, 1])).argmax())   # the bowler
                kpts[b + j] = r.keypoints.data[big].cpu().numpy()
        t2 = time.time()
        if np.isnan(kpts[:, 11, 0]).all():
            return {"rejected": {"reason": "The bowler was lost during the delivery.", "fix": "Keep the whole bowler in frame."}}
        ev = self.tcn.predict(features(kpts))
        arm = kpts[:, [R_SHOULDER, R_ELBOW, R_WRIST], 2]
        arm_conf = float(np.nanmean(arm)) if not np.isnan(arm).all() else 0.0
        if arm_conf < MIN_ARM_CONF:
            return {"rejected": {"reason": "The bowling arm isn't clearly visible.",
                                 "fix": "Film from the bowling-arm side, side-on, in good light."}}
        h, w = imgs[0].shape[:2]
        return {
            "width": w, "height": h, "frames": len(imgs),
            "ah": ev["ah"], "br": ev["br"], "ahScore": ev["ahScore"], "brScore": ev["brScore"],
            "ahSpread": ev["ahSpread"], "brSpread": ev["brSpread"], "armVisibility": arm_conf,
            "model": f"yolo26x-pose.pt @ {IMGSZ}",
            "keypoints": [None if np.isnan(v) else round(float(v), 1) for v in kpts.reshape(-1)],
            "decodeMs": int((t1 - t0) * 1000), "poseMs": int((t2 - t1) * 1000),
        }
