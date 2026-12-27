# Mehmonxona Boshqaruv Tizimi — ERD va Himoya Qo'llanmasi

Ushbu hujjat 14- va 15-amaliy mashg'ulotlar himoyasi uchun tayyorlangan.

## 1. Entity-Relationship Diagram (ERD)

```mermaid
erDiagram
    XONA_TURLARI ||--o{ XONALAR : "tur_id (1:N)"
    XONALAR ||--o{ BRONLAR : "xona_id (1:N)"
    MEHMONLAR ||--o{ BRONLAR : "mehmon_id (1:N)"
    BRONLAR ||--o{ TOLOVLAR : "bron_id (1:N)"

    XONA_TURLARI {
        int id PK
        varchar nomi UK
        text tavsif
        numeric kunlik_narx
        int sigim
    }
    XONALAR {
        int id PK
        varchar raqam UK
        int qavat
        int tur_id FK
        varchar holat
    }
    MEHMONLAR {
        int id PK
        varchar ism
        varchar familiya
        varchar passport UK
        varchar telefon UK
        varchar email UK
        timestamp royxat_sanasi
    }
    BRONLAR {
        int id PK
        int mehmon_id FK
        int xona_id FK
        date kirish_sana
        date chiqish_sana
        numeric jami_summa
        varchar holat
        timestamp yaratilgan
    }
    TOLOVLAR {
        int id PK
        int bron_id FK
        numeric summa
        varchar usul
        timestamp sana
    }
```

## 2. Normalizatsiya (3NF isboti)

- **1NF**: Har bir katakda atomar qiymatlar saqlanadi, takrorlanuvchi ustunlar/massivlar yo'q, har bir jadvalda `PRIMARY KEY` mavjud.
- **2NF**: Barcha jadvallarda bitta ustunli (`id`) birlamchi kalit ishlatilgan, demak qisman funksional bog'liqlik mavjud emas.
- **3NF**: Tranzitiv bog'liqliklar bartaraf etilgan. Masalan, `kunlik_narx` va `sigim` `xonalar` jadvalida emas, alohida `xona_turlari` jadvalida saqlanadi — agar Standart xona narxi o'zgarsa, faqat **bitta** qator yangilanadi (yangilash anomaliyasi yo'q).

## 3. Triggerlar va cheklovlar (yaxshilangan versiya)

| Obyekt | Jadval | Qachon ishlaydi | Vazifasi |
|---|---|---|---|
| `chk_sanalar` | `bronlar` | `CHECK` | `chiqish_sana > kirish_sana` bo'lishini kafolatlaydi |
| `hisobla_jami_summa()` | — | Funksiya | `kunlik_narx * (chiqish - kirish)` ni hisoblaydi |
| `t_bron_tekshir_hisobla` | `bronlar` | `BEFORE INSERT OR UPDATE` | Xonalarni `ORDER BY id FOR UPDATE` bilan qulflab (deadlock oldini olish), ta'mir va kesishgan sanani tekshiradi, `jami_summa` ni hisoblaydi |
| `t_bron_xona_holati` | `bronlar` | `AFTER INSERT OR UPDATE OF holat, xona_id OR DELETE` | Xona holatini avtomatik `Band` / `Bo'sh` ga o'tkazadi; `xona_id` almashtirilganda va `DELETE` qilinganda eski xonani ham bo'shatadi |
| `t_tolov_tekshir` | `tolovlar` | `BEFORE INSERT OR UPDATE` | Bekor bronga to'lov va ortiqcha to'lovni taqiqlaydi (`UPDATE` da `id <> NEW.id` bilan o'zini ikki marta sanamaydi) |
| `tezkor_bron()` | — | Funksiya | Bron + oldindan to'lovni bitta tranzaksiyada bajaradi (xato bo'lsa `ROLLBACK`) |

## 4. Tranzaksiya oqimi (`tezkor_bron`)

```mermaid
sequenceDiagram
    participant U as Foydalanuvchi (UI)
    participant API as FastAPI Backend
    participant DB as PostgreSQL
    U->>API: POST /api/bronlar
    API->>DB: BEGIN (with get_conn())
    API->>DB: SELECT tezkor_bron(...)
    DB->>DB: INSERT INTO bronlar (t_bron_tekshir_hisobla + t_bron_xona_holati)
    DB->>DB: INSERT INTO tolovlar (t_tolov_tekshir)
    alt Xato yo'q
        API->>DB: COMMIT
        API-->>U: 201 Created (v_bron_tafsilot)
    else Trigger yoki CHECK xatosi
        API->>DB: ROLLBACK
        API-->>U: 400 Bad Request (o'zbekcha xabar)
    end
```

## 5. Himoyada tez-tez beriladigan savollar

1. **Nima uchun `xona_turlari` alohida jadval?** — 3NF talabiga ko'ra: narx va sig'im xonaga emas, uning turiga bog'liq. Ma'lumot takrorlanishini va anomaliyalarni yo'qotadi.
2. **Bir vaqtning o'zida ikki kishi bitta xonani bron qilsa nima bo'ladi?** — `trg_bron_tekshir_hisobla` ichidagi `SELECT ... FROM xonalar WHERE id = NEW.xona_id FOR UPDATE` qatorni qulflaydi; ikkinchi so'rov birinchisi tugashini kutadi va kesishgan sana tekshiruvida rad etiladi.
3. **`UPDATE` paytida xona almashtirilsa deadlock bo'lmaydimi?** — Yo'q, chunki ikkala xona `ORDER BY id FOR UPDATE` bilan bir xil tartibda qulflanadi.
4. **Nima uchun `v_xonalar_holati` view'ida `LEFT JOIN LATERAL` ishlatilgan?** — Har bir xona uchun eng yaqin faol bronni bitta qatorda ko'rsatish uchun (bir xona bir necha marta takrorlanib ketmasligi uchun).
5. **Agar oldindan to'lov jami summadan katta kiritilsa, bron saqlanib qoladimi?** — Yo'q! `tezkor_bron()` va FastAPI `get_conn()` bitta tranzaksiyada ishlagani uchun `ROLLBACK` bajariladi va bron ham bekor qilinadi.
6. **Indekslar nima uchun kerak?** — `idx_bronlar_xona(xona_id, holat)`, `idx_xonalar_tur`, `idx_bronlar_mehmon`, `idx_tolovlar_bron` `JOIN` va `WHERE` filtrlashni tezlashtiradi.
