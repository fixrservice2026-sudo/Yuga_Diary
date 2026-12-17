import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Generates a clean A4 PDF for a Diary Note.
/// Uses Flutter's native TextPainter + Canvas so Tamil ligatures (உயிர்மெய்),
/// English text, and symbols render accurately without external font downloads.
Future<File> buildNotePdfFile({
  required String title,
  required String folder,
  required String createdAt,
  required String updatedAt,
  required String reminderText,
  required String content,
}) async {
  // High-DPI A4 canvas (2x of 595 x 842 pt)
  const double pageW = 1190;
  const double pageH = 1684;
  const double padX = 76;
  const double padTop = 70;
  const double padBottom = 86;
  const double contentW = pageW - padX * 2;
  const double maxBodyY = pageH - padBottom;

  final pdf = pw.Document();

  // Helper to paginate plain lines smoothly across multiple A4 pages.
  final List<String> paragraphs = content.split('\n');
  final List<String> pagesText = [];

  double estimateHeight(String text, {required double fontSize, required bool bold, required double maxW}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          height: 1.48,
          color: const Color(0xFF0F172A),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxW);
    return tp.height;
  }

  // First page starts below the header block (~210px height).
  const double firstPageHeaderH = 215;
  double currentY = padTop + firstPageHeaderH;
  final StringBuffer buf = StringBuffer();

  for (int i = 0; i < paragraphs.length; i++) {
    final line = paragraphs[i];
    final testLine = line.isEmpty ? ' ' : line;
    final h = estimateHeight(testLine, fontSize: 28, bold: false, maxW: contentW) + 8;

    if (currentY + h > maxBodyY && buf.isNotEmpty) {
      pagesText.add(buf.toString());
      buf.clear();
      currentY = padTop + 56;
    }

    buf.writeln(line);
    currentY += h;
  }
  if (buf.isNotEmpty || pagesText.isEmpty) {
    pagesText.add(buf.toString());
  }

  for (int pIdx = 0; pIdx < pagesText.length; pIdx++) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, pageW, pageH));

    // White background
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, pageW, pageH),
      Paint()..color = const Color(0xFFFFFFFF),
    );

    double y = padTop;

    if (pIdx == 0) {
      // Top accent bar
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(padX, 34, contentW, 10),
          const Radius.circular(5),
        ),
        Paint()..color = const Color(0xFF2563EB),
      );

      // Brand + Folder pill text
      final brandTp = TextPainter(
        text: TextSpan(
          text: "Yuga's Diary  •  Folder: $folder",
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Color(0xFF2563EB),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      brandTp.paint(canvas, Offset(padX, y));
      y += brandTp.height + 16;

      // Title
      final titleTp = TextPainter(
        text: TextSpan(
          text: title,
          style: const TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      titleTp.paint(canvas, Offset(padX, y));
      y += titleTp.height + 12;

      // Metadata
      final metaParts = <String>[
        'Saved: $createdAt',
        if (updatedAt.isNotEmpty) 'Updated: $updatedAt',
        if (reminderText.isNotEmpty) 'Reminder: $reminderText',
      ];
      final metaTp = TextPainter(
        text: TextSpan(
          text: metaParts.join('  •  '),
          style: const TextStyle(
            fontSize: 20,
            color: Color(0xFF64748B),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      metaTp.paint(canvas, Offset(padX, y));
      y += metaTp.height + 16;

      // Divider
      canvas.drawLine(
        Offset(padX, y),
        Offset(pageW - padX, y),
        Paint()
          ..color = const Color(0xFFE2E8F0)
          ..strokeWidth = 2,
      );
      y += 28;
    } else {
      final contTp = TextPainter(
        text: TextSpan(
          text: "$title (cont.)",
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: Color(0xFF64748B),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      contTp.paint(canvas, Offset(padX, y));
      y += contTp.height + 24;
    }

    // Body content
    final bodyTp = TextPainter(
      text: TextSpan(
        text: pagesText[pIdx].trimRight(),
        style: const TextStyle(
          fontSize: 28,
          height: 1.5,
          color: Color(0xFF1E293B),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: contentW);
    bodyTp.paint(canvas, Offset(padX, y));

    // Footer
    final footerTp = TextPainter(
      text: TextSpan(
        text: "Yuga's Diary  •  Page ${pIdx + 1} of ${pagesText.length}",
        style: const TextStyle(fontSize: 18, color: Color(0xFF94A3B8)),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: contentW);
    footerTp.paint(canvas, Offset(padX, pageH - 52));

    final picture = recorder.endRecording();
    final ui.Image img = await picture.toImage(pageW.toInt(), pageH.toInt());
    final ByteData? byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) continue;
    final Uint8List pngBytes = byteData.buffer.asUint8List();

    final memImg = pw.MemoryImage(pngBytes);
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Image(memImg, fit: pw.BoxFit.contain),
        ),
      ),
    );
  }

  final tempDir = await getTemporaryDirectory();
  final safeName = title
      .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .trim();
  final fileName = '${safeName.isEmpty ? 'Yugas_Note' : safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf';
  final outFile = File('${tempDir.path}/$fileName');
  await outFile.writeAsBytes(await pdf.save());
  return outFile;
}

/// Converts a Vault photo file into an A4 PDF ready to save/share.
Future<File> buildImagePdfFile({
  required File imageFile,
  required String title,
  required String category,
}) async {
  final bytes = await imageFile.readAsBytes();
  final image = pw.MemoryImage(bytes);

  final pdf = pw.Document();
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            "Yuga's Diary Vault  •  $category",
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600),
          ),
          pw.SizedBox(height: 12),
          pw.Expanded(
            child: pw.Center(
              child: pw.Image(image, fit: pw.BoxFit.contain),
            ),
          ),
        ],
      ),
    ),
  );

  final tempDir = await getTemporaryDirectory();
  final safeName = title
      .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .trim();
  final outFile = File('${tempDir.path}/${safeName.isEmpty ? 'Vault_Doc' : safeName}.pdf');
  await outFile.writeAsBytes(await pdf.save());
  return outFile;
}
