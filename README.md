# MyNotch — macOS Dynamic Notch Helper (Swift / AppKit + SwiftUI)

Aplikasi helper macOS berbasis **Notch** yang menggunakan **Apple Glassmorphism** (`NSVisualEffectView` behind-window blur + specular rim + animasi spring halus).

## Fitur Utama

1. **Deteksi Device & Physical Notch Otomatis (`DeviceNotchManager`)**
   - Mendeteksi model Mac (`hw.model` & `machdep.cpu.brand_string`), nama layar aktif (`NSScreen.localizedName`), serta keberadaan **Notch Fisik** menggunakan `NSScreen.safeAreaInsets.top` serta `auxiliaryTopLeftArea` & `auxiliaryTopRightArea`.
   - **Pada MacBook dengan Notch Fisik**: Saat *idle*, aplikasi bersembunyi tepat di balik ukuran notch fisik kamera (`width × height` notch asli). Saat ada aktivitas (musik menyala atau timer berjalan), indikator kecil muncul di telinga kiri/kanan notch. Ketika kursor *hover* di atas notch atau di area tepat di bawah notch, aplikasi beranimasi *spring* mulus keluar dari balik notch.
   - **Pada Layar Tanpa Notch Fisik**: Menampilkan *Dynamic Floating Pill* di tengah atas layar yang juga bertransisi mulus saat di-*hover*.

2. **Music Player (`MusicPlayerService`)**
   - Terintegrasi dengan **Apple Music** dan **Spotify** di macOS, dilengkapi **Built-in Ambient Focus Synth** (`AVAudioEngine`) serta pemutar file audio lokal (`AVAudioPlayer`) sehingga langsung dapat dimainkan kapan saja.

3. **Note Taker (`NotesService`)**
   - **Sidebar** daftar catatan di dalam notch: pencarian, pin ke atas (klik kanan → *Pin to Top*), tag warna, *one-click copy*, dan hapus dengan *Undo* selama 5 detik.
   - **Sticky note melayang**: *drag* sebuah catatan keluar dari notch (atau tekan tombol *Pop Out*) untuk menempelkannya di layar sebagai window sendiri. Tombol pin di window mengaktifkan mode *always on top* (ikut ke semua Space); saat dimatikan window berperilaku normal. Tombol *Dock* mengembalikannya ke notch. Posisi, ukuran, dan status pin tersimpan dan dipulihkan saat aplikasi dibuka lagi.
   - **Penyimpanan**: JSON di `~/Library/Application Support/MyNotch/notes.json` (penulisan atomic dengan *debounce*). Data lama dari `UserDefaults` dimigrasikan otomatis saat peluncuran pertama; file yang rusak tidak ditimpa melainkan diganti nama menjadi `notes.corrupt-<waktu>.json`.

4. **Clipboard Manager (`ClipboardService`)**
   - Memantau `NSPasteboard.general` secara *real-time*, mengklasifikasikan teks (`URL`, `Code`, `Text`), mendukung pencarian cepat, pin item favorit, dan salin ulang dengan sekali klik.

5. **Timer & Stopwatch (`TimerStopwatchService`)**
   - **Countdown Timer**: Preset cepat (`1m`, `5m`, `15m`, `25m Pomodoro`), tombol penyesuaian waktu (`-1m`, `-15s`, `+15s`, `+1m`), *circular progress ring*, serta indikator *live* di telinga notch saat ditutup.
   - **Stopwatch**: Presisi milidetik dengan pencatatan *Lap* & *Split Time*.

## Cara Menjalankan

```bash
# Build & bungkus menjadi aplikasi macOS (Sumbul.app)
./build-app.sh

# Jalankan aplikasi
open Sumbul.app
```
