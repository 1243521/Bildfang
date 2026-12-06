<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Bildfang-Symbol">
</p>

<h1 align="center">Bildfang</h1>

<p align="center">
  Bildschirmfotos aufnehmen, beschriften und weitergeben, direkt aus der Mac-Menüleiste.<br>
  Funktionsumfang angelehnt an Greenshot, als eigenständige native Mac-App.
</p>

<p align="center">
  macOS 14+ · Apple Silicon und Intel · Swift / AppKit · ohne Xcode-Projekt
</p>

![Editor](docs/images/editor.png)

## Funktionen

- **Aufnehmen:** Bereich, letzter Bereich, Fenster (auch verdeckte Teile) und Vollbild. Die Auswahl läuft auf einem eingefrorenen Bild mit Lupe, Fadenkreuz und Pixelmaßen; Fenster unter der Maus werden hervorgehoben.
- **Editor:** Rechteck, Ellipse, Linie, Pfeil, Freihand, Text, Sprechblase, Zähler, Hervorheben, Unkenntlich machen (verpixeln oder weichzeichnen) und Zuschneiden. Alle Objekte bleiben verschieb- und änderbar, mit Rückgängig und Wiederholen.
- **Effekte:** Drehen, Größe ändern, Schlagschatten, abgerissene Kanten, Rahmen, Graustufen, Farben umkehren.
- **Text im Bild (Live Text):** Text direkt im Bild markieren und mit ⌘C kopieren, wie in Vorschau. Eigenes Kürzel, um nur Text aus einem Bereich zu holen.
- **Ziele nach der Aufnahme:** Editor, Zwischenablage, direkt speichern, Speichern unter, Drucken, in einer App öffnen, E-Mail, oder jedes Mal fragen. Mehrere Ziele gleichzeitig möglich.
- **Kürzel:** mehrere pro Aktion, auch Zusatz-Maustasten (z. B. Logitech MX Master).
- **Projektdateien:** `.bildfang` speichert das Bild mit allen Objekten, später weiter bearbeitbar.
- **Einstellungen:** Ausgabeordner, Dateinamen-Muster mit Platzhaltern, Format (PNG, JPG, TIFF, BMP, GIF, HEIC), Mauszeiger, Ton, Verzögerung, Autostart.

![Text auswählen](docs/images/text-auswaehlen.png)

## Tastenkürzel

| Kürzel | Aktion |
| --- | --- |
| ⌥⇧1 | Bereich aufnehmen (ziehen = Bereich, klicken = Fenster) |
| ⌥⇧2 | Letzten Bereich erneut aufnehmen |
| ⌥⇧3 | Fenster aufnehmen |
| ⌥⇧4 | Vollbild aufnehmen |
| ⌥⇧5 | Text aus Bereich auswählen |

Bei der Auswahl zielen die Pfeiltasten pixelgenau (mit ⇧ 10 px), Esc bricht ab. Alle Kürzel lassen sich in den Einstellungen ändern.

Im Editor: Auswählen V, Rechteck R, Ellipse E, Linie L, Pfeil A, Freihand F, Text T, Sprechblase S, Zähler I, Hervorheben H, Unkenntlich O, Zuschneiden C. ⇧⌘T hebt allen erkannten Text hervor, ⌥⇧⌘C kopiert den gesamten Text.

## Installieren

1. Neueste `Bildfang.dmg` unter [Releases](../../releases) laden oder selbst bauen (siehe unten).
2. Bildfang in den Ordner Programme ziehen und öffnen. Das Symbol erscheint in der Menüleiste.
3. Beim ersten Aufnehmen fragt macOS nach **Bildschirm- und Systemaudioaufnahme**. Erlauben und Bildfang neu starten.
4. Nur für Maustasten als Auslöser: Freigabe unter **Datenschutz & Sicherheit > Bedienungshilfen**.

Die App ist mit einem Apple-Development-Zertifikat signiert, aber nicht notarisiert. Auf einem anderen Mac zeigt macOS deshalb beim ersten Öffnen eine Warnung; unter Datenschutz & Sicherheit hilft dann einmal "Trotzdem öffnen".

## Selbst bauen

Gebraucht werden nur die Xcode Command Line Tools.

```bash
./build.sh
```

Baut `build/Bildfang.app` als Universal-App und `build/Bildfang.dmg` zum Weitergeben. Signiert wird mit dem ersten gefundenen Apple-Development-Zertifikat, sonst ad hoc.

```bash
./build.sh install
```

Kopiert die App zusätzlich nach `/Applications` und startet sie.

## Testen

Zwei eingebaute Selbsttests laufen ohne Bedienung und beenden sich danach:

```bash
BILDFANG_SELFTEST=/tmp/bildfang-test build/Bildfang.app/Contents/MacOS/Bildfang
```

Öffnet den Editor mit jedem Objekttyp und Effekt und schreibt Fensterbilder, Export und einen Bericht in den Ordner.

```bash
BILDFANG_COPYTEST=/tmp/bildfang-copy build/Bildfang.app/Contents/MacOS/Bildfang
```

Prüft Markieren und Kopieren von Text im Editor und im Textfenster. Die Zwischenablage wird danach wiederhergestellt.

## Aufbau

| Datei | Inhalt |
| --- | --- |
| `Sources/main.swift` | App-Start, Menüleiste, Menüs, Kürzel registrieren |
| `Sources/Capture.swift` | Aufnahme mit ScreenCaptureKit, Auswahl-Overlay mit Lupe |
| `Sources/Editor.swift` | Editor-Fenster, Werkzeugleisten, Live Text im Editor |
| `Sources/Canvas.swift` | Zeichenfläche, Werkzeuge, Ziehen und Anfasser |
| `Sources/Elements.swift` | Objektmodell und Zeichnen |
| `Sources/Document.swift` | Dokument, Rückgängig, Effekte, Projektdatei |
| `Sources/Output.swift` | Ziele: speichern, kopieren, drucken, E-Mail, Hinweise |
| `Sources/OCR.swift` | Texterkennung (Vision), Live Text, Fenster "Text auswählen" |
| `Sources/Hotkeys.swift` | Globale Kürzel (Carbon) und Maustasten (Event Tap) |
| `Sources/Prefs.swift`, `PrefsWindow.swift` | Einstellungen |
| `Sources/SelfTest.swift`, `CopyTest.swift` | Selbsttests |
| `Icon/` | App-Symbol und Skript dazu |
| `docs/` | Brief und User Stories |

## Hinweis

Eigenbau für den persönlichen Gebrauch. Bildfang ist kein offizielles Greenshot-Produkt und verwendet keinen Code, keine Texte und keine Grafiken daraus.
