"""PostgreSQL bilan ishlash uchun ulanish va tranzaksiya yordamchilari."""

from __future__ import annotations

import os
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

import psycopg
from dotenv import load_dotenv
from psycopg.rows import dict_row

load_dotenv()

BASE_DIR = Path(__file__).resolve().parent.parent
SCHEMA_FILE = BASE_DIR / "database.sql"


def get_dsn() -> str:
    """Muhit o'zgaruvchilaridan PostgreSQL DSN satrini tuzadi."""
    url = os.getenv("DATABASE_URL", "").strip()
    if url:
        if url.startswith("postgres://"):
            url = "postgresql://" + url[len("postgres://") :]
        return url

    host = os.getenv("PGHOST", "localhost")
    port = os.getenv("PGPORT", "5432")
    dbname = os.getenv("PGDATABASE", "mehmonxona_db")
    user = os.getenv("PGUSER", "postgres")
    password = os.getenv("PGPASSWORD", "postgres")
    return f"host={host} port={port} dbname={dbname} user={user} password={password}"


def init_db_if_needed() -> bool:
    """Agar baza bo'sh bo'lsa (masalan, yangi Render DB), database.sql ni bir marta yuklaydi.

    Mavjud jadvallarga tegmaydi. Yuklangan bo'lsa True qaytaradi.
    """
    enabled = os.getenv("AUTO_INIT_DB", "true").strip().lower() in ("1", "true", "yes")
    if not enabled or not SCHEMA_FILE.exists():
        return False

    with get_conn() as conn:
        exists = conn.execute("SELECT to_regclass('public.xonalar') AS tbl").fetchone()
        if exists and exists["tbl"] is not None:
            return False

        sql_script = SCHEMA_FILE.read_text(encoding="utf-8")
        conn.execute(sql_script)
        return True


@contextmanager
def get_conn() -> Iterator[psycopg.Connection]:
    """Alohida PostgreSQL ulanishi ochadi va yopadi.

    O'qish va bitta amal uchun qulay; xato bo'lsa avtomatik rollback qilinadi.
    """
    conn = psycopg.connect(get_dsn(), row_factory=dict_row, autocommit=False)
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def format_pg_error(exc: psycopg.Error) -> str:
    """PostgreSQL xato xabarini foydalanuvchiga tushunarli Uzbek matnga aylantiradi."""
    msg = getattr(getattr(exc, "diag", None), "message_primary", None) or str(exc)
    constraint = getattr(getattr(exc, "diag", None), "constraint_name", None) or ""

    if isinstance(exc, psycopg.errors.UniqueViolation):
        if "passport" in constraint:
            return "Bu passport raqamiga ega mehmon allaqachon ro'yxatdan o'tgan."
        if "telefon" in constraint:
            return "Bu telefon raqamiga ega mehmon allaqachon ro'yxatdan o'tgan."
        if "email" in constraint:
            return "Bu email manzili allaqachon ishlatilgan."
        return f"Takroriy ma'lumot kiritildi ({constraint or msg})."

    if isinstance(exc, psycopg.errors.CheckViolation):
        if "chk_sanalar" in constraint:
            return "Chiqish sanasi kirish sanasidan keyin bo'lishi shart."
        if "passport" in constraint:
            return "Passport formati noto'g'ri. Namuna: AA1234567"
        if "telefon" in constraint:
            return "Telefon formati noto'g'ri. Namuna: +998901234567"
        if "email" in constraint:
            return "Email formati noto'g'ri."
        if "summa" in constraint:
            return "Summa 0 dan katta bo'lishi kerak."
        return f"Ma'lumot cheklovga mos emas ({constraint or msg})."

    if isinstance(exc, psycopg.errors.ForeignKeyViolation):
        if "bronlar_mehmon_id" in constraint:
            return "Bu mehmonning bronlari mavjud bo'lgani uchun o'chirib bo'lmaydi."
        if "bronlar_xona_id" in constraint:
            return "Tanlangan xona topilmadi yoki unga bog'liq bronlar bor."
        return "Bog'langan ma'lumot topilmadi yoki o'chirish taqiqlangan."

    if isinstance(exc, psycopg.errors.RaiseException):
        # Trigger va funksiyalardagi RAISE EXCEPTION xabarlari o'zbek tilida yozilgan
        return msg

    return msg
