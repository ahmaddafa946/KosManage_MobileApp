# Smart Maintenance Classification and Urgency

## Scope

KosManage Owner Mobile menampilkan dua rekomendasi klasifikasi kategori laporan:
- Multinomial Naive Bayes
- Linear SVM one-vs-rest dengan TF-IDF

KosManage juga menampilkan rekomendasi tingkat urgensi laporan dengan dua algoritma:
- Multinomial Naive Bayes
- Linear SVM one-vs-rest dengan TF-IDF

Klasifikasi kategori memakai nilai yang sesuai dengan constraint database:
`AC`, `electrical`, `plumbing`, `furniture`, `internet`, dan `other`.

Klasifikasi urgensi menghasilkan salah satu dari:
- `high`: indikasi risiko keselamatan atau kerusakan yang dapat menyebar dengan cepat.
- `medium`: fasilitas atau aktivitas normal terganggu dan perlu ditangani dalam waktu dekat.
- `low`: masalah ringan atau kosmetik yang tidak menghalangi penggunaan ruang secara aman.

## Model and data

Contoh pelatihan kategori ada di `lib/domain/services/maintenance_training_data.dart`.
Contoh pelatihan urgensi ada di `lib/domain/services/maintenance_urgency_classifier.dart`.

Kedua dataset adalah contoh sintetis yang disusun untuk pengembangan dan uji fungsional. Dataset tersebut bukan laporan tenant nyata, bukan data yang telah divalidasi oleh ahli, dan bukan dataset produksi.

Kedua model membaca gabungan judul dan deskripsi. SVM menggunakan representasi TF-IDF unigram, pendekatan linear one-vs-rest, hinge loss, dan optimisasi Pegasos deterministik.

Skor relatif Naive Bayes bukan probabilitas terkalibrasi. Margin SVM adalah nilai keputusan mentah, bukan persentase akurasi atau probabilitas.

## Owner experience and decision control

- Owner melihat rekomendasi Naive Bayes dan SVM berdampingan pada setiap kartu laporan maintenance di aplikasi Mobile.
- Hasil urgensi membantu Owner memilah laporan yang mungkin perlu ditangani lebih dahulu.
- Bila kedua model berbeda, teks tidak informatif, atau skor model lemah, aplikasi meminta Owner melakukan pemeriksaan manual.
- Prioritas yang dipilih penghuni tetap ditampilkan sebagai nilai tersimpan dari database.
- Rekomendasi ML hanya berupa saran di perangkat. Model tidak mengubah kolom `maintenance_reports.priority`, kategori, atau status secara otomatis.
- Owner tetap menjadi pengambil keputusan dan harus mempertimbangkan foto, kondisi lokasi, dan konteks laporan.

## Quality and release limitations

Unit tests menguji perilaku pada sejumlah kalimat contoh dan input kosong. Pengujian tersebut membuktikan fungsi dasar pada kasus uji, bukan akurasi model di dunia nyata.

Jangan menyatakan akurasi produksi dari starter examples. Sebelum model digunakan untuk keputusan operasional:
1. Kumpulkan laporan maintenance nyata yang telah dianonimkan.
2. Minta label kategori dan urgensi diperiksa manusia.
3. Pisahkan data train, validation, dan test secara stratified. Pastikan contoh test tidak ikut menjadi data latih.
4. Laporkan precision, recall, F1-score per kelas, macro-F1, accuracy, dan confusion matrix.
5. Tinjau kesalahan model dan perbarui dataset secara versioned.

Sampai dataset nyata tervalidasi, fitur ini merupakan alat bantu triase dan bukan pengganti pemeriksaan manusia.
