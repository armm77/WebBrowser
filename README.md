# WebBrowser

A web browser for [NEXTSPACE](https://github.com/trunkmaster/nextspace), built on GNUstep, with the look
and the habits of the browsers of NeXT and a current engine behind.

> 🌐 [Versión en español](README.es.md)

---

## Features

- Several pages in a window, private windows, and a full screen for videos
- An address field that also takes words to look for, paths of files, and shortcuts of your own
- Bookmarks inside others and with notes; it reads and writes the file of Netscape, that all browsers understand,
  and can look from time to time whether a page has changed
- History by days, by sites, or in the order of a window
- A filter of advertisements and of the windows they open, with a short list of its own and
  [EasyList](https://easylist.to) at the press of a button
- A panel with the files that are being received and the pages that are loading
- Another identity for the sites that refuse the browser, one by one
- A list of the sites that keep something in the computer, to delete it
- Find, print and the source of a page, with colours

---

## Screenshots

![A page and its buttons](Screenshots/Page.png)

![The bookmarks, with the note of the one chosen](Screenshots/Bookmarks.png)

![The preferences: advertisements](Screenshots/Preferences.png)

![A file that is being received](Screenshots/Activity.png)

---

## The engine

The browser is made with AppKit. What draws the pages is a program apart, `WebBrowserEngine`, because neither GTK
nor Qt can share a process with AppKit. There are two that do the same, and one is chosen when building:

| Engine | `WEBENGINE=` | Used by default in |
|---|---|---|
| Qt WebEngine 6 (Chromium) | `qt` | FreeBSD, Fedora and the others |
| WebKitGTK 4.1 | `webkit` | Debian, that gives no security fixes to Qt WebEngine |

The safety of the browser is that of its engine: keep the packages of the system up to date. In FreeBSD,
`pkg audit` says whether the installed one has known faults.

---

## Requirements

GNUstep, installed with the [NEXTSPACE build guide](https://github.com/trunkmaster/nextspace), clang, and one engine:

```bash
sudo pkg install gmake pkgconf qt6-webengine            # FreeBSD
sudo dnf install qt6-qtwebengine-devel                  # Fedora
sudo apt-get install libwebkit2gtk-4.1-dev              # Debian
```

---

## Building

From the folder of the sources, in `sh`, `bash` or `zsh`. In GNU/Linux the command is `make`; in FreeBSD, `gmake`:

```bash
. /Developer/Makefiles/GNUstep.sh
gmake
```

With the other engine:

```bash
gmake WEBENGINE=webkit
```

Try it without installing it:

```bash
openapp ./WebBrowser.app
```

Install it in `/Applications`, for all users. `sudo` does not keep the environment of GNUstep, so it is loaded
again. If you chose an engine, write the same `WEBENGINE=` here:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake install'
```

Remove it:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake uninstall'
```

---

## Known limits

- Without graphics acceleration, as in many virtual machines, Qt WebEngine shows no 3D graphics (WebGL).
- With WebKitGTK, only the windows that an advertisement opens directly are stopped; those that come through
  another address are not.
- The cookies of one engine are not those of the other: after changing it you have to sign in again.

---

## Project structure

```
WebBrowser/
├── WB*.h/m              — the browser: windows, bookmarks, history, preferences, filter
├── Engine/engine-qt.cpp — the engine with Qt WebEngine
├── Engine/engine.c      — the engine with WebKitGTK
├── English.lproj/       — the windows (.gorm), the start page, the help and the short list
├── Images/              — the icons
├── Screenshots/         — the pictures of this page
├── PB.project           — the project, for Builder
```

The project is kept with Builder and its windows with Designer.

---

## License

BSD 2-Clause. See `LICENSE`. Copyright © 2026 Andres Morales.

The engines are libraries of the system, with licenses of their own: Qt WebEngine and WebKitGTK, mostly LGPL.
EasyList does not come with the browser: it is received from its site when asked for.
