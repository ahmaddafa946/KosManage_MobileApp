import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/models/owner_management.dart';
import 'package:kos_manage_mobile/domain/services/excel_xlsx_builder.dart';

bool _hasZipMagic(Uint8List bytes) {
  return bytes.length > 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4b &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;
}

void main() {
  test(
    'buildExcelFileName follows KosManage_[Modul]_[Properti]_[Tanggal].xlsx',
    () {
      final name = buildExcelFileName(
        moduleName: 'Laporan Keuangan',
        propertyName: 'Kost Gacor #1',
        date: DateTime(2026, 12, 9),
      );
      expect(name, 'KosManage_Laporan_Keuangan_Kost_Gacor_1_20261209.xlsx');
    },
  );

  test('sanitizeExcelCellText neutralizes formula injection prefixes', () {
    expect(sanitizeExcelCellText('=SUM(A1:A5)'), "'=SUM(A1:A5)");
    expect(sanitizeExcelCellText('+123'), "'+123");
    expect(sanitizeExcelCellText('Kamar 101'), 'Kamar 101');
  });

  test(
    'buildRoomsXlsx produces valid OOXML archive and rejects empty list',
    () {
      expect(() => buildRoomsXlsx(const []), throwsStateError);

      final bytes = buildRoomsXlsx(const [
        OwnerRoom(
          id: 'r-1',
          roomNumber: 'A-01',
          floor: 1,
          price: 1500000,
          status: 'available',
          facilities: 'AC, WiFi',
          notes: '=CMD|calc',
        ),
      ]);

      expect(_hasZipMagic(bytes), isTrue);
      final rawText = latin1.decode(bytes);
      expect(rawText, contains('xl/workbook.xml'));
      expect(rawText, contains('xl/worksheets/sheet1.xml'));
      expect(rawText, contains('<v>1500000</v>'));
      expect(rawText, contains('&apos;=CMD|calc'));
    },
  );

  test('buildTenantsXlsx, buildPaymentsXlsx, and buildReportsAndFinanceXlsx produce valid workbooks', () {
    expect(() => buildTenantsXlsx(const []), throwsStateError);
    expect(() => buildPaymentsXlsx(const []), throwsStateError);
    expect(
      () => buildReportsAndFinanceXlsx(reports: const [], payments: const []),
      throwsStateError,
    );

    final tenantBytes = buildTenantsXlsx(const [
      OwnerTenant(
        id: 't-1',
        name: 'Ahmad',
        email: 'ahmad@example.com',
        phone: '081234567890',
        roomNumber: 'A-01',
        startDate: '2026-11-01',
        endDate: '2027-04-01',
        rentPrice: 1500000,
        status: 'active',
      ),
    ]);
    expect(_hasZipMagic(tenantBytes), isTrue);
    expect(latin1.decode(tenantBytes), contains('01/11/2026'));

    final paymentBytes = buildPaymentsXlsx(const [
      OwnerPayment(
        id: 'p-1',
        billingPeriod: '2026-12',
        dueDate: '2026-12-05',
        amountDue: 1500000,
        amountPaid: 1500000,
        status: 'paid',
        tenantName: 'Ahmad',
        roomNumber: 'A-01',
        paymentMethod: 'qris',
        paymentReference: 'REF-01',
      ),
    ]);
    expect(_hasZipMagic(paymentBytes), isTrue);
    expect(latin1.decode(paymentBytes), contains('QRIS'));

    final reportBytes = buildReportsAndFinanceXlsx(
      reports: const [
        OwnerMaintenanceReport(
          id: 'm-1',
          title: 'Pipa Bocor',
          description: 'Air menetes',
          category: 'plumbing',
          priority: 'high',
          status: 'in_progress',
          createdAt: '2026-12-02T10:00:00Z',
          roomNumber: 'A-01',
          tenantName: 'Ahmad',
        ),
      ],
      payments: const [
        OwnerPayment(
          id: 'p-1',
          billingPeriod: '2026-12',
          dueDate: '2026-12-05',
          amountDue: 1500000,
          amountPaid: 1500000,
          status: 'paid',
          tenantName: 'Ahmad',
          roomNumber: 'A-01',
        ),
      ],
    );
    expect(_hasZipMagic(reportBytes), isTrue);
    final reportText = latin1.decode(reportBytes);
    expect(reportText, contains('Ringkasan'));
    expect(reportText, contains('Laporan Pemeliharaan'));
    expect(reportText, contains('Pembayaran'));
  });
}
