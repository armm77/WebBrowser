# WebBrowser

Un navegador web para [NEXTSPACE](https://github.com/trunkmaster/nextspace), hecho con GNUstep, con el aspecto
y las costumbres de los navegadores de NeXT y un motor actual por detrás.

> 🌐 [English version](README.md)

---

## Qué hace

- Varias páginas en una ventana, ventanas privadas y pantalla completa para los vídeos
- Un campo de dirección que también admite palabras para buscar, rutas de archivos y atajos propios
- Marcadores dentro de otros y con notas; lee y escribe el archivo de Netscape, que entienden todos los
  navegadores, y puede mirar cada cierto tiempo si una página ha cambiado
- Historial por días, por sitios o en el orden de una ventana
- Un filtro de anuncios y de las ventanas que abren, con una lista corta propia y
  [EasyList](https://easylist.to) con solo pulsar un botón
- Un panel con los archivos que se reciben y las páginas que se cargan
- Otra identidad para los sitios que rechazan el navegador, uno por uno
- Una lista de los sitios que guardan algo en el equipo, para borrarlo
- Buscar, imprimir y ver el código de una página, con colores

---

## Capturas

![Una página y sus botones](Screenshots/Page.png)

![Los marcadores, con la nota del elegido](Screenshots/Bookmarks.png)

![Las preferencias: anuncios](Screenshots/Preferences.png)

![Un archivo que se está recibiendo](Screenshots/Activity.png)

---

## El motor

El navegador está hecho con AppKit. Las páginas las dibuja un programa aparte, `WebBrowserEngine`, porque ni GTK ni
Qt pueden compartir un proceso con AppKit. Hay dos que hacen lo mismo, y se elige uno al compilar:

| Motor | `WEBENGINE=` | Se usa, si no se dice nada, en |
|---|---|---|
| Qt WebEngine 6 (Chromium) | `qt` | FreeBSD, Fedora y los demás |
| WebKitGTK 4.1 | `webkit` | Debian, que no da arreglos de seguridad a Qt WebEngine |

El navegador es tan seguro como su motor: mantén al día los paquetes del sistema. En FreeBSD, `pkg audit` dice si
el instalado tiene fallos conocidos.

---

## Requisitos

GNUstep, instalado con la [guía de NEXTSPACE](https://github.com/trunkmaster/nextspace), clang y un motor:

```bash
sudo pkg install gmake pkgconf qt6-webengine            # FreeBSD
sudo dnf install qt6-qtwebengine-devel                  # Fedora
sudo apt-get install libwebkit2gtk-4.1-dev              # Debian
```

---

## Compilar

Desde la carpeta del código, en `sh`, `bash` o `zsh`. En GNU/Linux la orden es `make`; en FreeBSD, `gmake`:

```bash
. /Developer/Makefiles/GNUstep.sh
gmake
```

Con el otro motor:

```bash
gmake WEBENGINE=webkit
```

Probarlo sin instalarlo:

```bash
openapp ./WebBrowser.app
```

Instalarlo en `/Applications`, para todos los usuarios. `sudo` no conserva el entorno de GNUstep, así que se carga
otra vez. Si elegiste un motor, escribe aquí el mismo `WEBENGINE=`:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake install'
```

Quitarlo:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake uninstall'
```

---

## Límites conocidos

- Sin aceleración gráfica, como en muchas máquinas virtuales, Qt WebEngine no muestra gráficos 3D (WebGL).
- Con WebKitGTK solo se paran las ventanas que un anuncio abre directamente; las que llegan a través de otra
  dirección, no.
- Las cookies de un motor no son las del otro: al cambiarlo hay que volver a entrar en las cuentas.

---

## Estructura

```
WebBrowser/
├── WB*.h/m              — el navegador: ventanas, marcadores, historial, preferencias, filtro
├── Engine/engine-qt.cpp — el motor con Qt WebEngine
├── Engine/engine.c      — el motor con WebKitGTK
├── English.lproj/       — las ventanas (.gorm), la página de inicio, la ayuda y la lista corta
├── Images/              — los iconos
├── Screenshots/         — las imágenes de esta página
├── PB.project           — el proyecto, para Builder
```

El proyecto se lleva con Builder y sus ventanas con Designer.

---

## Licencia

BSD de 2 cláusulas. Véase `LICENSE`. Copyright © 2026 Andres Morales.

Los motores son bibliotecas del sistema, con sus propias licencias: Qt WebEngine y WebKitGTK, en su mayor parte LGPL.
EasyList no viene con el navegador: se recibe de su sitio cuando se pide.
