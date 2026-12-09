import 'dart:convert';
import 'dart:typed_data';

import '../models/owner_management.dart';

class ExcelSheetData {
  const ExcelSheetData({
    required this.name,
    required this.headers,
    required this.rows,
  });

  final String name;
  final List<String> headers;
  final List<List<Object?>> rows;
}

const Map<String, String> _roomStatusLabel = {
  'available': 'Tersedia',
  'occupied': 'Terisi',
  'maintenance': 'Perbaikan',
};

const Map<String, String> _tenantStatusLabel = {
  'active': 'Aktif',
  'inactive': 'Nonaktif',
};

const Map<String, String> _paymentStatusLabel = {
  'paid': 'Lunas',
  'partial': 'Sebagian',
  'unpaid': 'Belum Bayar',
  'overdue': 'Terlambat',
};

const Map<String, String> _paymentMethodLabel = {
  'cash': 'Tunai',
  'transfer': 'Transfer Bank',
  'ewallet': 'E-Wallet',
  'qris': 'QRIS',
};

const Map<String, String> _maintenanceStatusLabel = {
  'submitted': 'Diajukan',
  'in_progress': 'Diproses',
  'resolved': 'Selesai',
  'closed': 'Ditutup',
};

const Map<String, String> _maintenancePriorityLabel = {
  'low': 'Rendah',
  'medium': 'Sedang',
  'high': 'Tinggi',
};

/// Neutralizes spreadsheet formula injection (=, +, -, @, tab, CR) on text cells.
String sanitizeExcelCellText(Object? value) {
  if (value == null) return '';
  final str = value.toString().replaceAll('\u0000', '').trim();
  if (str.isEmpty) return '';
  final first = str[0];
  if (first == '=' ||
      first == '+' ||
      first == '-' ||
      first == '@' ||
      first == '\t' ||
      first == '\r') {
    return "'$str";
  }
  return str;
}

String formatIndonesianDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '-';
  final clean = raw.trim();
  if (clean.length >= 10) {
    final prefix = clean.substring(0, 10);
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(prefix);
    if (match != null) {
      return '${match.group(3)}/${match.group(2)}/${match.group(1)}';
    }
  }
  final parsed = DateTime.tryParse(clean);
  if (parsed == null) return sanitizeExcelCellText(clean);
  final d = parsed.day.toString().padLeft(2, '0');
  final m = parsed.month.toString().padLeft(2, '0');
  return '$d/$m/${parsed.year}';
}

String buildExcelFileName({
  required String moduleName,
  required String propertyName,
  DateTime? date,
}) {
  final now = date ?? DateTime.now();
  final safeModule = moduleName
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  final safePropRaw = propertyName
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  final safeProp = safePropRaw.isEmpty
      ? 'Kos'
      : (safePropRaw.length > 40 ? safePropRaw.substring(0, 40) : safePropRaw);
  final y = now.year.toString();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return 'KosManage_${safeModule.isEmpty ? 'Data' : safeModule}_${safeProp}_$y$m$d.xlsx';
}

Uint8List buildRoomsXlsx(List<OwnerRoom> rooms) {
  if (rooms.isEmpty) {
    throw StateError('Tidak ada data kamar untuk diekspor.');
  }
  return buildXlsxBytes([
    ExcelSheetData(
      name: 'Kamar',
      headers: const [
        'Nomor Kamar',
        'Lantai',
        'Harga Sewa (Rp)',
        'Status Kamar',
        'Fasilitas',
        'Catatan',
      ],
      rows: rooms
          .map(
            (r) => <Object?>[
              sanitizeExcelCellText(r.roomNumber),
              r.floor ?? '-',
              r.price,
              _roomStatusLabel[r.status] ?? sanitizeExcelCellText(r.status),
              sanitizeExcelCellText(r.facilities ?? '-'),
              sanitizeExcelCellText(r.notes ?? '-'),
            ],
          )
          .toList(),
    ),
  ]);
}

Uint8List buildTenantsXlsx(List<OwnerTenant> tenants) {
  if (tenants.isEmpty) {
    throw StateError('Tidak ada data penghuni untuk diekspor.');
  }
  return buildXlsxBytes([
    ExcelSheetData(
      name: 'Penghuni',
      headers: const [
        'Nama Penghuni',
        'Email',
        'Nomor Telepon',
        'Kamar',
        'Tanggal Mulai Sewa',
        'Tanggal Berakhir Sewa',
        'Harga Sewa (Rp)',
        'Status Penghuni',
      ],
      rows: tenants
          .map(
            (t) => <Object?>[
              sanitizeExcelCellText(t.name),
              sanitizeExcelCellText(t.email ?? '-'),
              sanitizeExcelCellText(t.phone ?? '-'),
              sanitizeExcelCellText(t.roomNumber ?? '-'),
              formatIndonesianDate(t.startDate),
              formatIndonesianDate(t.endDate),
              t.rentPrice,
              _tenantStatusLabel[t.status] ?? sanitizeExcelCellText(t.status),
            ],
          )
          .toList(),
    ),
  ]);
}

Uint8List buildPaymentsXlsx(List<OwnerPayment> payments) {
  if (payments.isEmpty) {
    throw StateError('Tidak ada data pembayaran untuk diekspor.');
  }
  return buildXlsxBytes([
    ExcelSheetData(
      name: 'Pembayaran',
      headers: const [
        'Nama Penghuni',
        'Kamar',
        'Periode Pembayaran',
        'Tanggal Pembayaran',
        'Nominal Tagihan (Rp)',
        'Nominal Pembayaran (Rp)',
        'Metode Pembayaran',
        'Status Pembayaran',
        'Referensi Transaksi',
      ],
      rows: payments
          .map(
            (p) => <Object?>[
              sanitizeExcelCellText(p.tenantName ?? '-'),
              sanitizeExcelCellText(p.roomNumber ?? '-'),
              sanitizeExcelCellText(p.billingPeriod),
              formatIndonesianDate(p.paymentDate ?? p.paidAt),
              p.amountDue,
              p.amountPaid,
              p.paymentMethod != null
                  ? (_paymentMethodLabel[p.paymentMethod] ??
                        sanitizeExcelCellText(p.paymentMethod))
                  : '-',
              _paymentStatusLabel[p.status] ?? sanitizeExcelCellText(p.status),
              sanitizeExcelCellText(p.paymentReference ?? '-'),
            ],
          )
          .toList(),
    ),
  ]);
}

Uint8List buildReportsAndFinanceXlsx({
  required List<OwnerMaintenanceReport> reports,
  required List<OwnerPayment> payments,
}) {
  if (reports.isEmpty && payments.isEmpty) {
    throw StateError('Tidak ada data laporan atau keuangan untuk diekspor.');
  }

  num totalDue = 0;
  num totalPaid = 0;
  num totalUnpaid = 0;
  num totalOverdue = 0;
  for (final p in payments) {
    totalDue += p.amountDue;
    totalPaid += p.amountPaid;
    final rem = p.remaining;
    if (p.status == 'overdue') {
      totalOverdue += rem;
    } else if (p.status != 'paid') {
      totalUnpaid += rem;
    }
  }

  final sheets = <ExcelSheetData>[
    ExcelSheetData(
      name: 'Ringkasan',
      headers: const ['Metrik Operasional & Keuangan', 'Nilai'],
      rows: [
        ['Total Tagihan (Rp)', totalDue],
        ['Total Pemasukan Terkonfirmasi (Rp)', totalPaid],
        ['Tagihan Belum Dibayar (Rp)', totalUnpaid],
        ['Tagihan Terlambat (Rp)', totalOverdue],
        ['Jumlah Laporan Pemeliharaan', reports.length],
      ],
    ),
    ExcelSheetData(
      name: 'Laporan Pemeliharaan',
      headers: const [
        'Judul Laporan',
        'Nama Penghuni',
        'Kamar',
        'Kategori',
        'Deskripsi',
        'Prioritas',
        'Status',
        'Tanggal Pelaporan',
      ],
      rows: reports
          .map(
            (r) => <Object?>[
              sanitizeExcelCellText(r.title),
              sanitizeExcelCellText(r.tenantName ?? '-'),
              sanitizeExcelCellText(r.roomNumber ?? '-'),
              sanitizeExcelCellText(r.category),
              sanitizeExcelCellText(r.description),
              _maintenancePriorityLabel[r.priority] ??
                  sanitizeExcelCellText(r.priority),
              _maintenanceStatusLabel[r.status] ??
                  sanitizeExcelCellText(r.status),
              formatIndonesianDate(r.createdAt),
            ],
          )
          .toList(),
    ),
    ExcelSheetData(
      name: 'Pembayaran',
      headers: const [
        'Nama Penghuni',
        'Kamar',
        'Periode',
        'Nominal Tagihan (Rp)',
        'Nominal Dibayar (Rp)',
        'Status',
      ],
      rows: payments
          .map(
            (p) => <Object?>[
              sanitizeExcelCellText(p.tenantName ?? '-'),
              sanitizeExcelCellText(p.roomNumber ?? '-'),
              sanitizeExcelCellText(p.billingPeriod),
              p.amountDue,
              p.amountPaid,
              _paymentStatusLabel[p.status] ?? sanitizeExcelCellText(p.status),
            ],
          )
          .toList(),
    ),
  ];

  return buildXlsxBytes(sheets);
}

/// Generates a valid OOXML `.xlsx` archive using standard ZIP (stored entries)
/// with freeze-pane header rows, autofilter, auto column widths, and numeric types.
Uint8List buildXlsxBytes(List<ExcelSheetData> sheets) {
  final files = <String, Uint8List>{};

  final contentTypesBuf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">',
    )
    ..write(
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>',
    )
    ..write('<Default Extension="xml" ContentType="application/xml"/>')
    ..write(
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>',
    )
    ..write(
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>',
    );

  final workbookBuf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
    )
    ..write('<sheets>');

  final wbRelsBuf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
    )
    ..write(
      '<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
    );

  for (var i = 0; i < sheets.length; i++) {
    final sheetIndex = i + 1;
    final sheet = sheets[i];
    final safeName = _safeSheetName(sheet.name);

    contentTypesBuf.write(
      '<Override PartName="/xl/worksheets/sheet$sheetIndex.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    );
    workbookBuf.write(
      '<sheet name="${_xmlEscape(safeName)}" sheetId="$sheetIndex" r:id="rId$sheetIndex"/>',
    );
    wbRelsBuf.write(
      '<Relationship Id="rId$sheetIndex" '
      'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
      'Target="worksheets/sheet$sheetIndex.xml"/>',
    );

    files['xl/worksheets/sheet$sheetIndex.xml'] = Uint8List.fromList(
      utf8.encode(_buildWorksheetXml(sheet)),
    );
  }

  contentTypesBuf.write('</Types>');
  workbookBuf.write('</sheets></workbook>');
  wbRelsBuf.write('</Relationships>');

  const rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';

  const stylesXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2">'
      '<font><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/></font>'
      '</fonts>'
      '<fills count="2">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '</fills>'
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="2">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '</cellXfs>'
      '</styleSheet>';

  files['[Content_Types].xml'] = Uint8List.fromList(
    utf8.encode(contentTypesBuf.toString()),
  );
  files['_rels/.rels'] = Uint8List.fromList(utf8.encode(rootRels));
  files['xl/workbook.xml'] = Uint8List.fromList(
    utf8.encode(workbookBuf.toString()),
  );
  files['xl/_rels/workbook.xml.rels'] = Uint8List.fromList(
    utf8.encode(wbRelsBuf.toString()),
  );
  files['xl/styles.xml'] = Uint8List.fromList(utf8.encode(stylesXml));

  return _encodeZipStore(files);
}

String _buildWorksheetXml(ExcelSheetData sheet) {
  final colCount = sheet.headers.length;
  final rowCount = sheet.rows.length + 1;
  final lastCol = _colLetter(colCount - 1);

  final widths = List<int>.generate(colCount, (c) {
    var maxLen = sheet.headers[c].length;
    for (final row in sheet.rows) {
      if (c < row.length && row[c] != null) {
        final len = row[c].toString().length;
        if (len > maxLen) maxLen = len;
      }
    }
    return (maxLen + 3).clamp(12, 46);
  });

  final buf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
    )
    ..write(
      '<sheetViews><sheetView tabSelected="1" workbookViewId="0">'
      '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
      '</sheetView></sheetViews>',
    )
    ..write('<cols>');

  for (var c = 0; c < colCount; c++) {
    buf.write(
      '<col min="${c + 1}" max="${c + 1}" width="${widths[c]}" customWidth="1"/>',
    );
  }
  buf.write('</cols><sheetData>');

  // Header row (bold style s="1")
  buf.write('<row r="1">');
  for (var c = 0; c < colCount; c++) {
    final ref = '${_colLetter(c)}1';
    buf.write(
      '<c r="$ref" s="1" t="inlineStr"><is><t>${_xmlEscape(sheet.headers[c])}</t></is></c>',
    );
  }
  buf.write('</row>');

  // Data rows
  for (var r = 0; r < sheet.rows.length; r++) {
    final rowNum = r + 2;
    final row = sheet.rows[r];
    buf.write('<row r="$rowNum">');
    for (var c = 0; c < colCount; c++) {
      final ref = '${_colLetter(c)}$rowNum';
      final val = c < row.length ? row[c] : '';
      if (val is num && val.isFinite) {
        buf.write('<c r="$ref" t="n"><v>$val</v></c>');
      } else {
        buf.write(
          '<c r="$ref" t="inlineStr"><is><t>${_xmlEscape(val?.toString() ?? '')}</t></is></c>',
        );
      }
    }
    buf.write('</row>');
  }

  buf.write('</sheetData>');
  if (colCount > 0) {
    buf.write('<autoFilter ref="A1:$lastCol$rowCount"/>');
  }
  buf.write('</worksheet>');
  return buf.toString();
}

String _safeSheetName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
  if (cleaned.isEmpty) return 'Data';
  return cleaned.length > 31 ? cleaned.substring(0, 31) : cleaned;
}

String _colLetter(int index) {
  var n = index;
  var result = '';
  while (n >= 0) {
    result = String.fromCharCode((n % 26) + 65) + result;
    n = (n ~/ 26) - 1;
  }
  return result;
}

String _xmlEscape(String input) {
  return input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

/// Minimal standards-compliant ZIP writer (method 0 = STORE) with IEEE 802.3 CRC-32.
Uint8List _encodeZipStore(Map<String, Uint8List> files) {
  final out = BytesBuilder(copy: false);
  final centralDirectory = BytesBuilder(copy: false);
  var entryCount = 0;

  for (final entry in files.entries) {
    final nameBytes = Uint8List.fromList(utf8.encode(entry.key));
    final data = entry.value;
    final crc = _crc32(data);
    final localOffset = out.length;

    // Local file header
    out.add(_u32(0x04034b50));
    out.add(_u16(20)); // version needed
    out.add(_u16(0)); // flags
    out.add(_u16(0)); // compression method = STORE
    out.add(_u16(0)); // mod time
    out.add(_u16(0)); // mod date
    out.add(_u32(crc));
    out.add(_u32(data.length));
    out.add(_u32(data.length));
    out.add(_u16(nameBytes.length));
    out.add(_u16(0)); // extra length
    out.add(nameBytes);
    out.add(data);

    // Central directory header
    centralDirectory.add(_u32(0x02014b50));
    centralDirectory.add(_u16(20)); // version made by
    centralDirectory.add(_u16(20)); // version needed
    centralDirectory.add(_u16(0)); // flags
    centralDirectory.add(_u16(0)); // compression = STORE
    centralDirectory.add(_u16(0)); // mod time
    centralDirectory.add(_u16(0)); // mod date
    centralDirectory.add(_u32(crc));
    centralDirectory.add(_u32(data.length));
    centralDirectory.add(_u32(data.length));
    centralDirectory.add(_u16(nameBytes.length));
    centralDirectory.add(_u16(0)); // extra length
    centralDirectory.add(_u16(0)); // comment length
    centralDirectory.add(_u16(0)); // disk start
    centralDirectory.add(_u16(0)); // internal attrs
    centralDirectory.add(_u32(0)); // external attrs
    centralDirectory.add(_u32(localOffset));
    centralDirectory.add(nameBytes);

    entryCount++;
  }

  final cdOffset = out.length;
  final cdBytes = centralDirectory.toBytes();
  out.add(cdBytes);

  // End of central directory record
  out.add(_u32(0x06054b50));
  out.add(_u16(0)); // disk num
  out.add(_u16(0)); // start disk
  out.add(_u16(entryCount));
  out.add(_u16(entryCount));
  out.add(_u32(cdBytes.length));
  out.add(_u32(cdOffset));
  out.add(_u16(0)); // comment len

  return out.toBytes();
}

Uint8List _u16(int v) => Uint8List.fromList([v & 0xff, (v >> 8) & 0xff]);

Uint8List _u32(int v) => Uint8List.fromList([
  v & 0xff,
  (v >> 8) & 0xff,
  (v >> 16) & 0xff,
  (v >> 24) & 0xff,
]);

final List<int> _crcTable = List<int>.generate(256, (i) {
  var c = i;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
  }
  return c;
});

int _crc32(Uint8List data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}
