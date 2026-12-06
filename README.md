# GKeys – Gboard-style keyboard for iPhone

Needs: a Mac with Xcode (free), an iPhone + cable, a free Apple ID.

1. Unzip, open Terminal in the folder, run:  ./setup.sh com.yourname
   (if macOS blocks it: right-click Terminal → run `bash setup.sh com.yourname`)
2. Xcode opens. Click the project (blue icon, top-left) → for BOTH targets
   (GKeys and GKeysKeyboard) → Signing & Capabilities → Team → your Apple ID.
   If it says the bundle ID is taken, re-run setup.sh with a different prefix.
3. Plug in the iPhone, pick it in the top bar, press ▶ Run.
   First time only: iPhone Settings → Privacy & Security → Developer Mode → On (restarts the phone),
   and Settings → General → VPN & Device Management → trust your Apple ID.
4. On the phone, GKeys opens → tap "Open Settings" → Keyboards → GKeys ON → Allow Full Access ON.
5. In any app, hold the 🌐 key and pick GKeys.

Free Apple ID builds expire after 7 days: plug in and press ▶ again (settings and pins are kept).
