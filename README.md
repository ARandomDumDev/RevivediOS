# Revived AI for iOS (unsigned IPA)

A native SwiftUI app for Revived AI (iOS 16+). The server (app.py, MariaDB, Ollama) keeps running on your computer.

1. Create a GitHub repository and upload the CONTENTS of this folder to the `main` branch, including `.github`.
2. Open Actions > Build unsigned IPA. It starts on push; "Run workflow" lets you set another server address.
3. Download the `RevivedAI-unsigned-ipa` artifact and unzip it to get the .ipa.
4. Sign it before installing (Sideloadly, AltStore or similar).

The server must be reachable over https. Run it behind your reverse proxy with `HTTPS=1`, and set `DOMAIN` if it is not revived.nexusnet.party.

The app uses the website as it is; no server code changes are needed.
