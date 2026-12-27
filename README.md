# Mehmonxona Boshqaruv Tizimi

PostgreSQL 13+ (3NF, triggerlar, funksiyalar, tranzaksiyalar, view'lar) + FastAPI + oddiy HTML/CSS/JS interaktiv xonalar xaritasi.

## Fayllar tuzilishi

- `database.sql` — yaxshilangan ma'lumotlar bazasi sxemasi, triggerlar, funksiyalar, view'lar va test ma'lumotlari
- `test_db.sql` — 10 ta avtomatik SQL testi (`ROLLBACK` bilan, bazani buzmaydi)
- `queries_himoya.sql` — himoya uchun qo'shimcha tahliliy so'rovlar (`JOIN`, `GROUP BY`, `FILTER`, Subquery, Window functions)
- `backend/` — FastAPI REST API (`db.py`, `main.py`)
- `frontend/` — interaktiv xonalar xaritasi, bronlar, mehmonlar, to'lovlar va hisobotlar UI
- `ERD_va_Himoya.md` — Mermaid ERD, 3NF tushuntirish, triggerlar jadvali va himoya savol-javoblari

## 1. PostgreSQL bazasini yaratish va sinash

Windows da PostgreSQL `psql` odatda `C:\Program Files\PostgreSQL\18\bin\psql.exe` (yoki `14\bin\psql.exe`) manzilida bo'ladi.

```powershell
# 1) Baza yaratish
createdb -U postgres mehmonxona_db

# 2) Jadvallar, triggerlar, view'lar va test ma'lumotlarini yuklash
psql -U postgres -d mehmonxona_db -f database.sql

# 3) Avtomatik SQL testlarni ishga tushirish (10 ta test)
psql -U postgres -d mehmonxona_db -v ON_ERROR_STOP=1 -f test_db.sql

# 4) Himoya uchun tahliliy so'rovlar
psql -U postgres -d mehmonxona_db -f queries_himoya.sql
```

## 2. FastAPI backend va web-ilovani ishga tushirish

```powershell
# 1) Virtual muhit va kutubxonalar (Python 3.10+ kerak)
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt

# 2) .env faylini sozlash (PGPORT va PGPASSWORD ni o'zingiznikiga moslang)
copy .env.example .env

# 3) Serverni ishga tushirish
uvicorn backend.main:app --reload
```

Brauzerda oching:
- Interaktiv xonalar xaritasi: `http://127.0.0.1:8000`
- Avtomatik Swagger API hujjati: `http://127.0.0.1:8000/docs`
