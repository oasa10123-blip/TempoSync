# TempoSync AUv3 — Swift / iPadOS Audio Unit v3 + Host App

โปรเจ็คเวอร์ชัน **Swift + C++ Real-Time DSP** สำหรับติดตั้งบน **iPad** เป็นไฟล์ `.ipa` และใช้งานเป็นปลั๊กอิน **AUv3 (`aufx` / `WSDL` / `SDSP`)** ใน DAW บน iPadOS เช่น **AUM, Loopy Pro, Cubasis, Logic Pro for iPad, GarageBand**

## ความสามารถครบชุดเหมือนเวอร์ชัน Web / Win32 VST2
- **Input 1 → CH1 (Vocal Delay) + CH2 (Vocal Harmony & Formant)**: ใช้ Input 1 รับเสียงร้องเพียงช่องเดียวส่งเข้าทั้ง **CH1 Synced Delay** (Sync BPM ผ่าน WebSocket `1/1`–`1/32`, `Normal / Dot 1.5× / Triplet`, Stereo / Ping-Pong, Feedback LPF/HPF, Tempo Glide, Input Gate) และ **CH2 Vocal Harmony** (`key:0..11` หรือ `Am/C`, ขั้นคู่ `-8ve`..`+8ve`, Formant `-12..+12 st`) พร้อม Level, Pan, Mute แยกอิสระ
- **Input 2 → CH3 (Guitar Looper)**: รับสัญญาณกีตาร์จาก Input 2 เข้าสู่ **CH3 Looper** (บันทึกได้สูงสุด 90 วินาที พร้อม Loop Seam Crossfade และ Soft-Clip Overdub) ควบคุมครบทั้ง `REC`, `PLAY`, `STOP`, `DUB`, `RESET` และปรับ `Loop Level`, `Thru Level`, `CH3 Pan`, `CH3 Mute`
- **3-Channel Studio Mixer**: โหมด `Split L/R` (`Vocal CH1+CH2 → Left`, `Guitar Looper CH3 → Right`) และ `Pan Mix` (กำหนดซ้าย/ขวาอิสระทั้ง CH1, CH2, CH3)
- **WebSocket Control (`URLSessionWebSocketTask`)**: รับ BPM, `inputMute`, `mute_ch1` / `mute_ch2` / `mute_ch3`, `key:0..11` / `key:Am`, `interval`, `formant`, `harmony:on/off` และคำสั่ง Looper (`rec`, `play`, `stop`, `dub`, `reset`) ได้โดยตรงทั้งในโหมด Standalone App และใน AUv3 Extension
- **Persistent Memory + Standalone Audio Setup**: จำค่าพารามิเตอร์ล่าสุดทั้งหมด (รวมถึงคีย์, โหมด, มิกเซอร์, bypass, URL) เปิดแอปขึ้นมาใหม่ใช้ค่าเดิมทันที พร้อมหน้าตั้งค่า **Input/Output Device, Sample Rate (`44.1 / 48 / 96 kHz`) และ Buffer (`64–1024`)** สำหรับโหมด Standalone (เมื่อใช้งานแบบ AUv3 ใน AUM / Logic Pro / Cubasis จะใช้ค่า Sample Rate และ Buffer ของแอป Host โดยอัตโนมัติ + รองรับการบันทึกค่าไว้กับโปรเจ็ค DAW ผ่าน `fullState`)


---

## วิธี Build เป็นไฟล์ `.ipa` เพื่อติดตั้งบน iPad

> หมายเหตุ: การคอมไพล์เป็น `.ipa` สำหรับ iPad ต้องใช้ **Xcode บน macOS** (หรือ GitHub Actions `macos-15` ที่เตรียมไว้ให้ใน `.github/workflows/build-ipad-ipa.yml`)

### วิธีที่ 1: Build บน Mac ด้วย Xcode (แนะนำหากมี Mac)
```bash
cd swift
brew install xcodegen
xcodegen generate
open WsSyncDelay.xcodeproj
```
1. ใน Xcode เลือก **Signing & Capabilities** ของทั้ง Target `WsSyncDelay` และ `WsSyncDelayAUv3` แล้วเลือก **Team (Apple ID)** ของคุณ
2. เสียบ iPad แล้วกด **Run (`Cmd+R`)** เพื่อติดตั้งลง iPad ทันที หรือเลือก **Product → Archive → Distribute App** เพื่อส่งออกเป็นไฟล์ `.ipa`

### วิธีที่ 2: สร้าง `.ipa` ผ่าน GitHub Actions (ไม่ต้องมีเครื่อง Mac)
1. Push โฟลเดอร์นี้ขึ้น GitHub repository แล้วรัน Workflow **`Build iPad IPA (TempoSync AUv3)`**
2. ดาวน์โหลดไฟล์ **`WsSyncDelay-iPad-unsigned.ipa`** จากหน้า Artifacts
3. นำไฟล์ `.ipa` ไปติดตั้งลง iPad ผ่าน **Sideloadly**, **AltStore**, **SideStore** หรือเซ็นด้วย Apple Developer Certificate

---

## การใช้งาน AUv3 บน iPad
1. เปิดแอป **TempoSync AUv3** บน iPad อย่างน้อย 1 ครั้ง เพื่ออนุญาตสิทธิ์ **Local Network** (สำหรับเชื่อม `ws://...`) และตั้งค่า WebSocket URL (ค่าจะแชร์อัตโนมัติไปยัง AUv3 ผ่าน App Group `group.com.studiodsp.wssyncdelay`)
2. เปิด **AUM / Cubasis / Logic Pro for iPad** → เลือก Audio Effect **AUv3** → **StudioDSP: TempoSync Delay**
3. หากใช้ออดิโออินเตอร์เฟซแบบ 2 Input (**Input 1 = ไมค์ร้อง (CH1 Delay + CH2 Harmony)**, **Input 2 = กีตาร์ (CH3 Looper)**) ให้เลือก Output Mode เป็น **Split L/R** (ร้องออกซ้าย / กีตาร์ลูปออกขวา) หรือ **Pan Mix** ได้ทันที
