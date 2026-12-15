import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:versatile_cbt/app_branding.dart';
import 'package:versatile_cbt/screens/student_login_page.dart';

void main() {
  testWidgets(
    'Login Versatile CBT meminta kode sekolah, email, dan password',
    (tester) async {
      // Beri ruang agar semua elemen halaman login dapat ditata pada ukuran
      // layar uji yang konsisten, tanpa bergantung pada ukuran layar bawaan.
      tester.view.physicalSize = const Size(1080, 2160);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: StudentLoginPage()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StudentLoginPage), findsOneWidget);
      expect(find.text(AppBranding.appName), findsOneWidget);
      expect(find.text('Kode Sekolah'), findsOneWidget);
      expect(find.text('Alamat E-mail'), findsOneWidget);

      final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
      expect(fields, hasLength(3));

      // Field pertama untuk kode sekolah.
      expect(fields[0].decoration?.hintText, 'Masukkan kode sekolah');
      expect(fields[0].textCapitalization, TextCapitalization.characters);

      // Field kedua untuk alamat e-mail.
      expect(fields[1].decoration?.hintText, 'nama@sekolah.sch.id');
      expect(fields[1].keyboardType, TextInputType.emailAddress);

      // Field ketiga untuk password. Pemeriksaan dilakukan pada properti
      // TextField agar tidak tergantung pada teks hint yang bisa ikut terdeteksi
      // sebagai teks Password oleh finder pada versi Flutter tertentu.
      expect(fields[2].decoration?.hintText, 'Password');
      expect(fields[2].obscureText, isTrue);
    },
  );
}
