// The glyph for a kind of file - a PDF, a spreadsheet, a song... (see
// CardFooter.fileGlyphKind) - or the plain file glyph for any other. White is
// baked into the art, like the chip glyphs: it sits on an accent tile.
import { fileGlyphKind } from '../stack/CardFooter';

export function fileGlyphFor(fileName: string): Resource {
  const kind: string = fileGlyphKind(fileName);
  if (kind === 'pdf') return $r('app.media.ic_file_pdf');
  if (kind === 'doc') return $r('app.media.ic_file_doc');
  if (kind === 'sheet') return $r('app.media.ic_file_sheet');
  if (kind === 'slides') return $r('app.media.ic_file_slides');
  if (kind === 'txt') return $r('app.media.ic_file_txt');
  if (kind === 'data') return $r('app.media.ic_file_data');
  if (kind === 'code') return $r('app.media.ic_file_code');
  if (kind === 'archive') return $r('app.media.ic_file_archive');
  if (kind === 'audio') return $r('app.media.ic_file_audio');
  if (kind === 'video') return $r('app.media.ic_file_video');
  if (kind === 'package') return $r('app.media.ic_file_package');
  if (kind === 'ebook') return $r('app.media.ic_file_ebook');
  if (kind === 'font') return $r('app.media.ic_file_font');
  if (kind === 'disc') return $r('app.media.ic_file_disc');
  return $r('app.media.ic_chip_file');
}
