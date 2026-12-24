# Nekomaci

A native desktop clock for macOS. Four characters hold the time and hop when their digits change. The clock sits behind your windows and lets clicks through.

## Run on your Mac

On macOS 14 or later, run these commands from the project directory. Building requires Apple Command Line Tools and Node.js 20+. You don’t need full Xcode, npm packages or Übersicht.

```sh
make app
open .native-build/Nekomaci.app
```

Click the **cat in the menu bar**. Choose **Arrange…** to move or resize the clock, **Calendar…** to browse months, or **Timer Girl** to count down 5, 15 or 25 minutes. Each of the four layouts remembers its own characters.

This is a local build, not a notarized download. [Mac guide](native/README.md) · [Development and tests](docs/development.md)

## Web preview

Try the [live clock](https://zx.ugo.si/neko/) or run `npm run dev` and open [127.0.0.1:4173](http://127.0.0.1:4173/). The preview uses local time, sample system readings and separate browser settings.

[Optional Übersicht widget](docs/development.md#widget-setup)

## Art, code and rights

Based on [ねこみみ時計 / 猫刻](https://web.archive.org/web/20041019215840/http://haka.sakura.ne.jp/neko/) (2004). Artwork by 日下こかげ, original clock by 八ツ墓.

[WTFPL](LICENSE) covers new code only. The sprites, overlays, [bitmap lettering](uebersicht-widgets/lib/companion/REFERENCE-LETTERING.md) and images containing them are **not cleared for public hosting or redistribution**. See [NOTICE](NOTICE).
