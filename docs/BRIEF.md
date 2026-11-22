# Bildfang - Brief

Ein schlanker, nativer Mac-Nachbau des Funktionsumfangs von Greenshot (Open-Source-Screenshot-Tool fuer Windows).
Eigener Name, eigenes Symbol, keine Texte oder Grafiken aus Greenshot.

## Wer, wofuer
Fuer mich selbst: schnell Bildschirmausschnitte aufnehmen, beschriften, unkenntlich machen und weitergeben.

## Kern
- Lebt in der Menueleiste (wie Greenshot im Tray), kein Dock-Symbol.
- Globale Tastenkuerzel: Bereich, letzter Bereich, Fenster, Vollbild.
- Bereichsauswahl auf eingefrorenem Bild mit Lupe, Fadenkreuz, Koordinaten und Groesse; Fenster unter der Maus werden hervorgehoben und per Klick gewaehlt.
- Ziele nach der Aufnahme: Editor, Zwischenablage, direkt speichern, Speichern unter, Drucken, In App oeffnen, E-Mail, Teilen; optional "jedes Mal fragen".
- Editor: Rechteck, Ellipse, Linie, Pfeil, Freihand, Text, Sprechblase, Zaehler, Hervorheben (Text/Bereich/Graustufen/Lupe), Unkenntlich (Verpixeln/Weichzeichnen), Zuschneiden; Objekte verschieben/skalieren, Farben, Linienstaerke, Schatten; Rueckgaengig/Wiederholen; Effekte (Schlagschatten, abgerissene Kanten, Rahmen, Graustufen, Invertieren, Drehen, Groesse aendern); Zoom; bearbeitbare Projektdatei (.bildfang).
- Einstellungen: Tastenkuerzel, Ausgabeordner, Dateinamen-Muster mit Platzhaltern, Format (PNG/JPG/TIFF/BMP/GIF/HEIC), JPEG-Qualitaet, Mauszeiger, Ton, Verzoegerung, Lupe, Fensterschatten, Autostart.

## Nicht drin
Imgur-/Cloud-Upload (braucht API-Schluessel), Internet-Explorer-Aufnahme (gibt es auf dem Mac nicht).

## Technik
AppKit, Swift 6, macOS 14+, ScreenCaptureKit (SCScreenshotManager), Carbon-Hotkeys (keine Bedienungshilfen-Freigabe noetig), nur Bildschirmaufnahme-Berechtigung. Bau mit swiftc und build.sh wie bei Pegel.
