# SPDX-License-Identifier: MIT
# Every extension that CPython 3.13 knows without a file of the system's; the answers are CPython's.
import mimetypes

mimetypes.knownfiles[:] = []
names = """3g2 3gp 3gpp 3gpp2 a aac adts ai aif aifc aiff ass au avi avif bat bcpio bin bmp c cdf cpio csh css csv dll doc
dot dvi eml eps etx exe gif gtar h h5 hdf heic heif htm html ico ief jpe jpeg jpg js json ksh latex loas m1v m3u m3u8 man
markdown md me mht mhtml mif mjs mov movie mp2 mp3 mp4 mpa mpe mpeg mpg ms n3 nc nq nt nws o obj oda opus p12 p7c pbm pdf
pfx pgm pl png pnm pot ppa ppm pps ppt ps pwz py pyc pyo qt ra ram ras rdf rgb roff rst rtf rtx sgm sgml sh shar snd so
src srt sv4cpio sv4crc svg swf t tar tcl tex texi texinfo tif tiff tr trig tsv txt ustar vcf vtt wasm wav webm webmanifest
webp wiz wsdl xbm xlb xls xml xpdl xpm xsl xwd zip""".split()
for name in names:
    kind, encoding = mimetypes.guess_type("name." + name)
    print(name, kind, encoding, mimetypes.guess_extension(kind), " ".join(mimetypes.guess_all_extensions(kind)))
