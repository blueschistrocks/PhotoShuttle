# Photo Shuttle

Pick photos and videos on your iPhone, then download them on any Mac, Windows or Linux
computer on the same Wi-Fi. The computer only needs a web browser.

## Build the app (no Xcode needed)

1. On github.com, create a new repository. Public repositories build for free.
2. Unzip this project. In Finder press **Command + Shift + .** (period) so the hidden
   `.github` folder shows. GitHub needs that folder to build the app.
3. In the repository, choose **uploading an existing file**. Drag in everything inside the
   PhotoShuttle folder, including `.github`, then choose **Commit changes**.
4. Open the **Actions** tab and wait for "Build app" to get a green tick.
5. Open that build and download **PhotoShuttle-ipa** under Artifacts. Unzip it to get
   `PhotoShuttle.ipa`.

If the build gets a red cross, open it and copy the text under "Show errors".

## Install it with Sideloadly

1. Connect your iPhone by USB and open Sideloadly.
2. Drag in `PhotoShuttle.ipa`, enter your Apple ID and choose **Start**.
3. On the iPhone, trust your Apple ID in Settings > General > VPN & Device Management.
4. If asked, turn on Settings > Privacy & Security > Developer Mode. The iPhone restarts.

With a free Apple ID, repeat steps 1 and 2 every 7 days.

## Use it

1. Open Photo Shuttle and tap **Add photos**.
2. On the computer, type the address the app shows into a browser, then enter the code.
3. Choose **Download all**, or tick the ones you want.

Keep the app open on the iPhone until the downloads finish.

## If the computer can't connect

- Check that both devices are on the same Wi-Fi. Guest and public networks often block this.
- Type `http://`, not `https://`.
- Turn off any VPN on either device.
- In iPhone Settings > Privacy & Security > Local Network, allow Photo Shuttle if it's listed.
- Some browsers warn about downloads over `http`. Choose **Keep**.

## Privacy

Photos go straight from the phone to the computer and never to an online service. They aren't
encrypted on the way, so use a Wi-Fi network you trust, such as the one at home.
