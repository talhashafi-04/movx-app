# movx app

movx V1 measures a side-on bowling delivery on the phone: it finds the **Arm Horizontal (AH)** and
**Ball Release (BR)** frames and shows them with the bowler's skeleton. Screening estimate only, not an
ICC legality ruling.

- `app/`: Flutter app (Android + web). The Android build runs everything on the phone with LiteRT:
  YOLO26n pose on every frame to find the delivery, then YOLO26x (int8 weights) on the ~150 frames
  around it, then the AH/BR event TCN (`android/.../core/Tcn.kt`, matches the Python model on 27/27 clips).
- `server/`: dev server (FastAPI) running the same pipeline in Python, and serving the web build of the app.

The models, research code and dataset live in [talhashafi-04/movx](https://github.com/talhashafi-04/movx).

## Build the APK

Needs Flutter 3.47+ and the Android SDK (platform 35).

```
cd app
flutter build apk --release --target-platform android-arm64
# -> build/app/outputs/flutter-apk/app-release.apk
```

Unit tests (Kotlin TCN and pose decoding against Python fixtures):
`cd app/android && ./gradlew :app:testDebugUnitTest -Dmovx.fixtures=<fixtures dir>`

## Run the dev server

```
cd app && flutter build web --release --no-web-resources-cdn && cd ..
cd server && pip install -r requirements.txt
MOVX_MODELS=../app/android/app/src/main/assets/models MOVX_WEB=../app/build/web \
  uvicorn server:app --host 0.0.0.0 --port 7860
```

Open http://localhost:7860 and upload a clip.

## Cloud GPU pass (optional)

The phone always scans the whole clip itself. With the cloud option it then cuts out the ~150-frame
delivery window (no re-encode), uploads it, and the cloud runs YOLO26x at 1280 px plus the TCN on a T4.
If the upload fails the phone measures the window itself with the int8 model.

```bash
pip install modal && modal setup
modal secret create movx-api MOVX_API_KEY=<long random string>
modal deploy server/modal_app.py            # prints the URL
cd app && flutter build apk --release --target-platform android-arm64 \
  --dart-define=MOVX_CLOUD_URL=<url> --dart-define=MOVX_CLOUD_KEY=<key>
```

Without `MOVX_CLOUD_URL` the app hides the option. Server code: `server/gpu_pass.py`, `server/api.py`, `server/modal_app.py`.

## Brand

`app/tool/make_brand.py` draws the "Joint" mark and regenerates the launcher and web icons.
