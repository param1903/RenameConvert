import Foundation

/// The `--help` text. Kept beside the CLI so the dispatch stays small.
enum CLIUsage {
    static var text: String {
        """
        RenameConvert \(AppInfo.version)

        Running with no arguments starts the menu bar app.

        QA helpers:
          --tools                 Show where magick / ffmpeg / pandoc were found
          --parse "<filename>"    Explain how a filename will be interpreted
          --dry-run <file>        Convert to a hidden probe file; original is never touched
                                  (add --keep to inspect the probe file)
          --convert <file>        Full pipeline: convert, then move the original to the Trash
                                  (name it ...+keep.ext to leave the original in place)
          --privacy-check <file>  Say whether a file can be made clean (runs on a copy;
                                  the file itself is never touched)
          --audit <folder>        List files whose contents disagree with their extension
          --picked <file>        Convert a file the way the "Convert a File…" button does
          --transcribe <file>    Transcribe a recording the way the Finder Transcribe service
                                   does (the file keeps its name; the text file lands beside it)
          --formats <file>       List the output formats the Convert chooser offers for a file
          --to <ext> <file> [--pages 8-15,20] [--dpi 300] [--keep]
                             Convert a file to <ext> the way the Convert chooser does;
                             for a PDF or document becoming a picture, --pages chooses
                             the pages, --dpi the resolution (72–1200, default 300) and
                             --keep leaves the original (the chooser and a plain rename
                             ask in a window instead)
          --space <path>          Show free space as the conversion guard sees it
          --explain <error>       Show the guidance a failed conversion would give
          --folder <path>         Apply a folder's +modifiers to the pictures inside it
          --presets [defaults]    Show the active shortcuts (or the built-in list)
          --voices               List languages with an installed speech voice (text to speech)
          --speech [languages|summary]  Show the Speech Recognition permission (the app asks
                                  for it); "languages" lists the models on this Mac,
                                  "summary" prints the wording of the Settings button
          --login status|on|off   Show or set "open at login"
          --settings [tab]        Open the Settings window on a tab:
                                  folders, formats, tools or about

        Supported now:
          images:    jpg png webp heic tiff gif bmp avif ico, plus pdf
          drawings:  svg and psd are read and become pictures
          video:     mp4 mov m4v mkv webm avi, and animated gif
          also read: wmv flv ts m2ts — sources only, never written
          audio:     mp3 m4a aac wav flac ogg opus aiff
          documents: md markdown docx odt rtf html epub tex txt rst org ipynb pdf
          PDF:       a simple document is printed by macOS; Markdown and picture-heavy
                     documents need tectonic
          OCR:       image renamed to name+ocr.txt, name+ocr.md or name+ocr.markdown
          speech:    recording or video renamed to name.txt (or .md, .markdown) — Apple Speech
          photos:    a photo renamed to .pdf becomes a one-page PDF (ImageMagick)
          originals: +keep leaves the original next to the converted file
        """
    }
}
