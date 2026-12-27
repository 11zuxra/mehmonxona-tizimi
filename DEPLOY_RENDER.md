# Render.com ga joylash qo'llanmasi (24/7 bepul doimiy ssilka)

Bu qo'llanma orqali **Mehmonxona Boshqaruv Tizimi** va uning **PostgreSQL** bazasi internetga joylanadi. Kompyuteringiz o'chiq bo'lsa ham istalgan telefondan va kompyuterdan bitta doimiy **`https://...onrender.com`** ssilka bilan ochiladi.

---

## 1-qadam. GitHub ga yuklash

1. [github.com](https://github.com) saytida akkaunt oching (agar yo'q bo'lsa) va **`New repository`** tugmasini bosing.
2. Repo nomini masalan **`mehmonxona-tizimi`** deb yozib, **`Create repository`** ni bosing.
3. Quyidagi fayl/papkalarni GitHub ga yuklang:
   - `backend/`
   - `frontend/`
   - `database.sql`
   - `requirements.txt`
   - `render.yaml`
   - `Procfile`
   - `.python-version`
   - `.gitignore`
   - `README.md`, `ERD_va_Himoya.md`, `queries_himoya.sql`, `test_db.sql`

> **MUHIM:** `.env`, `.venv/` va `cloudflared.exe` fayllarini **yuklamang**! (`.gitignore` ularni git orqali avtomatik yashiradi.)

### Variant A — GitHub saytining o'zidan (eng osoni, Git dasturisiz)
1. Yangi repo sahifasida **`uploading an existing file`** linkini bosing.
2. Yuqoridagi fayllarni (`.env`, `.venv`, `cloudflared.exe` dan **tashqari**) sudrab tashlang va **`Commit changes`** ni bosing.

### Variant B — PowerShell / Git orqali
```powershell
cd C:\Users\Lenovo\.gemini\antigravity\scratch\mehmonxona_tizimi
git init
git add .
git commit -m "Mehmonxona boshqaruv tizimi"
git branch -M main
git remote add origin https://github.com/<USERNAME>/mehmonxona-tizimi.git
git push -u origin main
```

---

## 2-qadam. Render.com da ishga tushirish (1 marta bosish — Blueprint)

1. [render.com](https://render.com) saytiga kiring va **GitHub** bilan ro'yxatdan o'ting.
2. Yuqori o'ng burchakda **`New +`** → **`Blueprint`** ni tanlang.
3. `mehmonxona-tizimi` GitHub repository'ngizni tanlang.
4. Render **`render.yaml`** faylini avtomatik o'qib, 2 ta xizmat yaratadi:
   - **`mehmonxona-db`** — bepul PostgreSQL baza
   - **`mehmonxona-tizimi`** — bepul FastAPI web-server (`DATABASE_URL` avtomatik ulanadi)
5. **`Apply`** (yoki `Create Blueprint`) tugmasini bosing va **2–4 daqiqa** kuting.

---

## 3-qadam. Tayyor ssilkani olish

Deploy tugagach, Render sizga **`https://mehmonxona-tizimi.onrender.com`** (yoki o'xshash) doimiy ssilka beradi.

- Birinchi marta ishga tushganda **`backend/main.py`** baza bo'sh ekanini o'zi aniqlab, **`database.sql`** (barcha jadvallar, triggerlar, funksiyalar, view'lar va test ma'lumotlari) ni **avtomatik yuklaydi** — qo'lda SQL kiritish shart emas!
- Shu ssilkani endi istagan odamga yuborishingiz mumkin: telefonda ham, kompyuterda ham, 24/7 ishlaydi.

> **Bepul tarif eslatmasi:**
> - Saytga **15 daqiqa** hech kim kirmasa, Render uni "uyqu"ga tushiradi; keyingi birinchi kirishda uyg'onishi uchun **30–60 soniya** kutish kerak bo'ladi (xato emas).
> - Render bepul PostgreSQL bazasi **30 kundan keyin** muddati tugaydi (himoya va namoyish uchun yetarli; kerak bo'lsa yangisini yaratishingiz bilan `database.sql` yana avtomatik yuklanadi).
