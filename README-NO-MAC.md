# Install GKeys on iPhone without a Mac (Windows PC + free Apple ID)

GitHub is a free website. Here it just builds the app for you on its own computers.

## Part A – Build the app (about 15 min)
1. On your PC: right-click GKeys.zip > Extract All. Open the folder until you see App, Keyboard, Config, .github.
2. Go to github.com > Sign up (free) > confirm your email.
3. Top right "+" > New repository. Name: gkeys. Choose Public. Click Create repository.
4. Click the link "uploading an existing file". Open the extracted folder, press Ctrl+A, and drag EVERYTHING inside it into the browser page. Wait for the uploads, then click the green "Commit changes".
5. Click the "Actions" tab. If a green button says "I understand my workflows, go ahead and enable them", click it.
6. Left side: "Build GKeys IPA". Right side: "Run workflow" > green "Run workflow".
7. Wait about 8 minutes, refresh. Green tick = done. Click the run, scroll to "Artifacts", click GKeys-ipa, extract the download. Inside is GKeys.ipa.
   Red cross = failed: click it and send me the red error text.

## Part B – Put it on the iPhone (about 15 min)
8. Install on the PC: iTunes and iCloud (from apple.com, not the Microsoft Store), and Sideloadly (sideloadly.io).
9. Plug in the iPhone with a cable, tap Trust.
10. Open Sideloadly, drag GKeys.ipa in, type your Apple ID, press Start, enter password and code.
11. iPhone: Settings > Privacy & Security > Developer Mode > On (phone restarts). If you don't see it, it appears after step 10.
12. iPhone: Settings > General > VPN & Device Management > your Apple ID > Trust.
13. Open GKeys > Open Settings > Keyboards > GKeys On > Allow Full Access On.
14. In any app, hold the globe key and pick GKeys.

Expires after 7 days: plug in, press Start in Sideloadly again. Settings are kept.
