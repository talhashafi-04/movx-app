# movx app

movx V1 measures a side-on bowling delivery on the phone: it finds the **Arm Horizontal (AH)** and
**Ball Release (BR)** frames and shows them with the bowler's skeleton. Screening estimate only, not an
ICC legality ruling.

- `app/`: Flutter app (Android + web). The Android build runs everything on the phone with LiteRT:
  YOLO26n pose on every frame to find the delivery, then YOLO26x (int8 weights) on the ~150 frames
  around it, then the AH/BR event TCN (`android/.../core/Tcn.kt`, matches the Python model on 27/27 clips).
  Without a team server the app runs on the phone only: no sign-in, and the squad, sessions, settings and
  an index of the deliveries live in a SQLite database on the phone (`app/lib/local_db_native.dart`). One
  person can switch between the coach and admin views there.
- `backend/`: the optional team server (FastAPI + PostgreSQL): accounts with admin approval, each coach's squad and
  sessions, deliveries the coach uploads (result, keypoints and the frames around the delivery), the
  admin's review queue and screening settings. Tests in `backend/tests`.
- `deploy/`: Docker Compose stack for the team server with automatic HTTPS, backups, and
  [the setup guide](deploy/README.md).
- `server/`: dev server (FastAPI) running the same pipeline in Python, and serving the web build of the app.

The models, research code and dataset live in [talhashafi-04/movx](https://github.com/talhashafi-04/movx).

## Build the APK

Needs Flutter 3.47+ and the Android SDK (platform 35).

```
cd app
flutter build apk --release --target-platform android-arm64
# -> build/app/outputs/flutter-apk/app-release.apk
```

Built like this, the app starts on the phone only. Add `--dart-define=MOVX_API=https://your-server` to
build a team server's address in, so it opens on the sign-in screen instead; otherwise a phone connects
later from the account menu (**Connect to a team server**), and a coach's squad and sessions move to their
account.

Database tests (SQLite, including the move from 1.6/1.7 JSON files): `cd app && flutter test`.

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

## Brand

`app/tool/make_brand.py` draws the "Joint" mark and regenerates the launcher and web icons.
