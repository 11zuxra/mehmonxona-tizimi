"""Mehmonxona boshqaruv tizimi — FastAPI backend (2-bosqich)."""

from __future__ import annotations

from contextlib import asynccontextmanager
from datetime import date
from decimal import Decimal
import logging
from pathlib import Path
from typing import Literal, Optional

import psycopg
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from backend.db import format_pg_error, get_conn, init_db_if_needed

logger = logging.getLogger(__name__)
BASE_DIR = Path(__file__).resolve().parent.parent
FRONTEND_DIR = BASE_DIR / "frontend"


@asynccontextmanager
async def lifespan(_app: FastAPI):
    try:
        initialized = init_db_if_needed()
        if initialized:
            logger.info("Bo'sh baza aniqlandi: database.sql avtomatik yuklandi.")
    except Exception as exc:
        logger.warning("Baza avtomatik tekshirilmadi: %s", exc)
    yield


app = FastAPI(
    title="Mehmonxona Boshqaruv Tizimi API",
    description="PostgreSQL 13+ (3NF, triggerlar, tranzaksiyalar, view'lar) bilan ishlaydigan REST API.",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ---------------------------------------------------------------------
# Pydantic modellar (so'rov ma'lumotlarini tekshirish)
# ---------------------------------------------------------------------
class MehmonCreate(BaseModel):
    ism: str = Field(..., min_length=1, max_length=50)
    familiya: str = Field(..., min_length=1, max_length=50)
    passport: str = Field(..., min_length=9, max_length=9, examples=["AA1234567"])
    telefon: str = Field(..., min_length=13, max_length=13, examples=["+998901234567"])
    email: Optional[str] = Field(default=None, max_length=100)


class BronCreate(BaseModel):
    mehmon_id: int = Field(..., gt=0)
    xona_id: int = Field(..., gt=0)
    kirish_sana: date
    chiqish_sana: date
    oldindan_tolov: Decimal = Field(default=Decimal("0"), ge=0)
    usul: Literal["Naqd", "Karta", "O'tkazma"] = "Naqd"


class BronUpdate(BaseModel):
    holat: Optional[Literal["Faol", "Yakunlangan", "Bekor qilingan"]] = None
    xona_id: Optional[int] = Field(default=None, gt=0)
    kirish_sana: Optional[date] = None
    chiqish_sana: Optional[date] = None


class TolovCreate(BaseModel):
    bron_id: int = Field(..., gt=0)
    summa: Decimal = Field(..., gt=0)
    usul: Literal["Naqd", "Karta", "O'tkazma"] = "Naqd"


class XonaHolatUpdate(BaseModel):
    holat: Literal["Bo'sh", "Ta'mirda"]


def _handle_pg_error(exc: psycopg.Error) -> None:
    detail = format_pg_error(exc)
    if isinstance(exc, psycopg.errors.OperationalError):
        raise HTTPException(status_code=503, detail=f"Ma'lumotlar bazasiga ulanib bo'lmadi: {detail}")
    if isinstance(exc, psycopg.errors.UniqueViolation):
        raise HTTPException(status_code=409, detail=detail)
    raise HTTPException(status_code=400, detail=detail)


# ---------------------------------------------------------------------
# 1. Sog'liqni tekshirish
# ---------------------------------------------------------------------
@app.get("/api/health")
def health_check():
    try:
        with get_conn() as conn:
            row = conn.execute("SELECT current_database() AS db, version() AS ver").fetchone()
        return {"status": "ok", "database": row["db"], "postgres": row["ver"].split(",")[0]}
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 2. Xona turlari va xonalar (v_xonalar_holati)
# ---------------------------------------------------------------------
@app.get("/api/xona-turlari")
def list_room_types():
    try:
        with get_conn() as conn:
            rows = conn.execute(
                """
                SELECT id, nomi, tavsif, kunlik_narx, sigim
                FROM xona_turlari
                ORDER BY kunlik_narx
                """
            ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.get("/api/xonalar")
def list_rooms(
    qavat: Optional[int] = Query(default=None, ge=1, le=30),
    holat: Optional[str] = Query(default=None),
    xona_turi: Optional[str] = Query(default=None),
):
    conditions = []
    params = []
    if qavat is not None:
        conditions.append("qavat = %s")
        params.append(qavat)
    if holat:
        conditions.append("holat = %s")
        params.append(holat)
    if xona_turi:
        conditions.append("xona_turi = %s")
        params.append(xona_turi)

    where_sql = f"WHERE {' AND '.join(conditions)}" if conditions else ""
    try:
        with get_conn() as conn:
            rows = conn.execute(
                f"""
                SELECT * FROM v_xonalar_holati
                {where_sql}
                ORDER BY qavat, xona_raqami
                """,
                params,
            ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.get("/api/xonalar/bosh")
def search_free_rooms(kirish: date = Query(...), chiqish: date = Query(...)):
    if chiqish <= kirish:
        raise HTTPException(status_code=400, detail="Chiqish sanasi kirish sanasidan keyin bo'lishi kerak.")
    try:
        with get_conn() as conn:
            rows = conn.execute(
                """
                SELECT x.id AS xona_id,
                       x.raqam AS xona_raqami,
                       x.qavat,
                       t.nomi AS xona_turi,
                       t.kunlik_narx,
                       t.sigim,
                       hisobla_jami_summa(x.id, %s, %s) AS taxminiy_summa
                FROM xonalar x
                JOIN xona_turlari t ON t.id = x.tur_id
                WHERE x.holat <> 'Ta''mirda'
                  AND NOT EXISTS (
                      SELECT 1 FROM bronlar b
                      WHERE b.xona_id = x.id
                        AND b.holat = 'Faol'
                        AND b.kirish_sana < %s
                        AND b.chiqish_sana > %s
                  )
                ORDER BY x.qavat, x.raqam
                """,
                (kirish, chiqish, chiqish, kirish),
            ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.patch("/api/xonalar/{xona_id}/holat")
def update_room_status(xona_id: int, payload: XonaHolatUpdate):
    try:
        with get_conn() as conn:
            faol = conn.execute(
                "SELECT COUNT(*) AS cnt FROM bronlar WHERE xona_id = %s AND holat = 'Faol'",
                (xona_id,),
            ).fetchone()
            if faol["cnt"] > 0:
                raise HTTPException(
                    status_code=409,
                    detail="Bu xonada faol bron mavjud. Avval bronni yakunlang, bekor qiling yoki boshqa xonaga ko'chiring.",
                )
            row = conn.execute(
                "UPDATE xonalar SET holat = %s WHERE id = %s RETURNING id, raqam, holat",
                (payload.holat, xona_id),
            ).fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Xona topilmadi.")
        return row
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.get("/api/hisobla-narx")
def calculate_price(xona_id: int = Query(..., gt=0), kirish: date = Query(...), chiqish: date = Query(...)):
    try:
        with get_conn() as conn:
            row = conn.execute(
                "SELECT hisobla_jami_summa(%s, %s, %s) AS jami_summa",
                (xona_id, kirish, chiqish),
            ).fetchone()
        return {
            "xona_id": xona_id,
            "kirish_sana": kirish,
            "chiqish_sana": chiqish,
            "kunlar": (chiqish - kirish).days,
            "jami_summa": row["jami_summa"],
        }
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 3. Mehmonlar CRUD
# ---------------------------------------------------------------------
@app.get("/api/mehmonlar")
def list_guests(q: Optional[str] = Query(default=None)):
    try:
        with get_conn() as conn:
            if q:
                like = f"%{q.strip()}%"
                rows = conn.execute(
                    """
                    SELECT m.*,
                           COUNT(b.id) FILTER (WHERE b.holat = 'Faol') AS faol_bronlar
                    FROM mehmonlar m
                    LEFT JOIN bronlar b ON b.mehmon_id = m.id
                    WHERE m.ism ILIKE %s OR m.familiya ILIKE %s
                       OR m.passport ILIKE %s OR m.telefon ILIKE %s
                    GROUP BY m.id
                    ORDER BY m.id DESC
                    """,
                    (like, like, like, like),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT m.*,
                           COUNT(b.id) FILTER (WHERE b.holat = 'Faol') AS faol_bronlar
                    FROM mehmonlar m
                    LEFT JOIN bronlar b ON b.mehmon_id = m.id
                    GROUP BY m.id
                    ORDER BY m.id DESC
                    """
                ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.post("/api/mehmonlar", status_code=201)
def create_guest(payload: MehmonCreate):
    email = payload.email.strip() if payload.email and payload.email.strip() else None
    try:
        with get_conn() as conn:
            row = conn.execute(
                """
                INSERT INTO mehmonlar (ism, familiya, passport, telefon, email)
                VALUES (%s, %s, %s, %s, %s)
                RETURNING *
                """,
                (
                    payload.ism.strip(),
                    payload.familiya.strip(),
                    payload.passport.strip().upper(),
                    payload.telefon.strip(),
                    email,
                ),
            ).fetchone()
        return row
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.delete("/api/mehmonlar/{mehmon_id}")
def delete_guest(mehmon_id: int):
    try:
        with get_conn() as conn:
            row = conn.execute(
                "DELETE FROM mehmonlar WHERE id = %s RETURNING id",
                (mehmon_id,),
            ).fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Mehmon topilmadi.")
        return {"deleted": True, "id": mehmon_id}
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 4. Bronlar (tezkor_bron tranzaksiyasi + v_bron_tafsilot)
# ---------------------------------------------------------------------
@app.get("/api/bronlar")
def list_bookings(
    holat: Optional[str] = Query(default=None),
    q: Optional[str] = Query(default=None),
):
    conditions = []
    params = []
    if holat:
        conditions.append("holat = %s")
        params.append(holat)
    if q:
        like = f"%{q.strip()}%"
        conditions.append("(mehmon ILIKE %s OR xona ILIKE %s OR xona_turi ILIKE %s)")
        params.extend([like, like, like])
    where_sql = f"WHERE {' AND '.join(conditions)}" if conditions else ""
    try:
        with get_conn() as conn:
            rows = conn.execute(
                f"""
                SELECT * FROM v_bron_tafsilot
                {where_sql}
                ORDER BY bron_id DESC
                """,
                params,
            ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.post("/api/bronlar", status_code=201)
def create_booking(payload: BronCreate):
    """Bron va oldindan to'lovni bitta PostgreSQL tranzaksiyasida yaratadi (COMMIT/ROLLBACK)."""
    try:
        with get_conn() as conn:
            # tezkor_bron ichida triggerlar ham ishlaydi; xato bo'lsa hammasi rollback qilinadi
            res = conn.execute(
                "SELECT tezkor_bron(%s, %s, %s, %s, %s, %s) AS bron_id",
                (
                    payload.mehmon_id,
                    payload.xona_id,
                    payload.kirish_sana,
                    payload.chiqish_sana,
                    payload.oldindan_tolov,
                    payload.usul,
                ),
            ).fetchone()
            bron = conn.execute(
                "SELECT * FROM v_bron_tafsilot WHERE bron_id = %s",
                (res["bron_id"],),
            ).fetchone()
        return bron
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.patch("/api/bronlar/{bron_id}")
def update_booking(bron_id: int, payload: BronUpdate):
    updates = []
    params = []
    if payload.holat is not None:
        updates.append("holat = %s")
        params.append(payload.holat)
    if payload.xona_id is not None:
        updates.append("xona_id = %s")
        params.append(payload.xona_id)
    if payload.kirish_sana is not None:
        updates.append("kirish_sana = %s")
        params.append(payload.kirish_sana)
    if payload.chiqish_sana is not None:
        updates.append("chiqish_sana = %s")
        params.append(payload.chiqish_sana)

    if not updates:
        raise HTTPException(status_code=400, detail="Yangilash uchun kamida bitta maydon yuboring.")

    params.append(bron_id)
    try:
        with get_conn() as conn:
            updated = conn.execute(
                f"UPDATE bronlar SET {', '.join(updates)} WHERE id = %s RETURNING id",
                params,
            ).fetchone()
            if not updated:
                raise HTTPException(status_code=404, detail="Bron topilmadi.")
            bron = conn.execute(
                "SELECT * FROM v_bron_tafsilot WHERE bron_id = %s",
                (bron_id,),
            ).fetchone()
        return bron
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.delete("/api/bronlar/{bron_id}")
def delete_booking(bron_id: int):
    try:
        with get_conn() as conn:
            row = conn.execute(
                "DELETE FROM bronlar WHERE id = %s RETURNING id",
                (bron_id,),
            ).fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Bron topilmadi.")
        return {"deleted": True, "id": bron_id}
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 5. To'lovlar
# ---------------------------------------------------------------------
@app.get("/api/tolovlar")
def list_payments(bron_id: Optional[int] = Query(default=None, gt=0)):
    try:
        with get_conn() as conn:
            if bron_id is not None:
                rows = conn.execute(
                    """
                    SELECT p.id, p.bron_id, p.summa, p.usul, p.sana,
                           m.ism || ' ' || m.familiya AS mehmon,
                           x.raqam AS xona
                    FROM tolovlar p
                    JOIN bronlar b ON b.id = p.bron_id
                    JOIN mehmonlar m ON m.id = b.mehmon_id
                    JOIN xonalar x ON x.id = b.xona_id
                    WHERE p.bron_id = %s
                    ORDER BY p.sana DESC, p.id DESC
                    """,
                    (bron_id,),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT p.id, p.bron_id, p.summa, p.usul, p.sana,
                           m.ism || ' ' || m.familiya AS mehmon,
                           x.raqam AS xona
                    FROM tolovlar p
                    JOIN bronlar b ON b.id = p.bron_id
                    JOIN mehmonlar m ON m.id = b.mehmon_id
                    JOIN xonalar x ON x.id = b.xona_id
                    ORDER BY p.sana DESC, p.id DESC
                    """
                ).fetchall()
        return rows
    except psycopg.Error as exc:
        _handle_pg_error(exc)


@app.post("/api/tolovlar", status_code=201)
def create_payment(payload: TolovCreate):
    try:
        with get_conn() as conn:
            row = conn.execute(
                """
                INSERT INTO tolovlar (bron_id, summa, usul)
                VALUES (%s, %s, %s)
                RETURNING id, bron_id, summa, usul, sana
                """,
                (payload.bron_id, payload.summa, payload.usul),
            ).fetchone()
        return row
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 6. Tahliliy hisobotlar (JOIN, GROUP BY, Subquery, Window functions)
# ---------------------------------------------------------------------
@app.get("/api/hisobotlar/umumiy")
def analytics_summary():
    try:
        with get_conn() as conn:
            kpi = conn.execute(
                """
                SELECT
                    (SELECT COUNT(*) FROM xonalar) AS jami_xona,
                    (SELECT COUNT(*) FROM xonalar WHERE holat = 'Bo''sh') AS bosh_xona,
                    (SELECT COUNT(*) FROM xonalar WHERE holat = 'Band') AS band_xona,
                    (SELECT COUNT(*) FROM xonalar WHERE holat = 'Ta''mirda') AS tamirda_xona,
                    (SELECT COUNT(*) FROM mehmonlar) AS jami_mehmon,
                    (SELECT COUNT(*) FROM bronlar WHERE holat = 'Faol') AS faol_bronlar,
                    (SELECT COALESCE(SUM(summa), 0) FROM tolovlar) AS jami_daromad,
                    (SELECT COALESCE(SUM(qarz), 0) FROM v_bron_tafsilot WHERE holat = 'Faol') AS jami_qarz
                """
            ).fetchone()

            tur_boyicha = conn.execute(
                """
                SELECT t.nomi AS xona_turi,
                       COUNT(b.bron_id) AS bronlar_soni,
                       COALESCE(SUM(b.jami_summa), 0) AS jami_hisoblangan,
                       COALESCE(SUM(b.tolangan), 0) AS amalda_tolangan,
                       COALESCE(SUM(b.qarz), 0) AS jami_qarz
                FROM xona_turlari t
                LEFT JOIN v_bron_tafsilot b
                       ON b.xona_turi = t.nomi AND b.holat <> 'Bekor qilingan'
                GROUP BY t.id, t.nomi
                ORDER BY amalda_tolangan DESC, t.kunlik_narx
                """
            ).fetchall()

            qavat_boyicha = conn.execute(
                """
                SELECT qavat,
                       COUNT(*) AS jami_xona,
                       COUNT(*) FILTER (WHERE holat = 'Bo''sh') AS bosh,
                       COUNT(*) FILTER (WHERE holat = 'Band') AS band,
                       COUNT(*) FILTER (WHERE holat = 'Ta''mirda') AS tamirda,
                       ROUND(100.0 * COUNT(*) FILTER (WHERE holat = 'Band') / NULLIF(COUNT(*), 0), 1) AS bandlik_foizi
                FROM xonalar
                GROUP BY qavat
                ORDER BY qavat
                """
            ).fetchall()

            usul_boyicha = conn.execute(
                """
                SELECT usul,
                       COUNT(*) AS tolovlar_soni,
                       SUM(summa) AS jami_summa,
                       ROUND(100.0 * SUM(summa) / SUM(SUM(summa)) OVER (), 1) AS ulush_foiz
                FROM tolovlar
                GROUP BY usul
                ORDER BY jami_summa DESC
                """
            ).fetchall()

            top_mehmonlar = conn.execute(
                """
                SELECT m.id, m.ism || ' ' || m.familiya AS mehmon, m.telefon,
                       COUNT(b.id) AS bronlar_soni,
                       SUM(b.jami_summa) AS jami_sarflagan
                FROM mehmonlar m
                JOIN bronlar b ON b.mehmon_id = m.id AND b.holat <> 'Bekor qilingan'
                GROUP BY m.id, m.ism, m.familiya, m.telefon
                HAVING SUM(b.jami_summa) > (
                    SELECT AVG(mehmon_jami) FROM (
                        SELECT SUM(jami_summa) AS mehmon_jami
                        FROM bronlar WHERE holat <> 'Bekor qilingan'
                        GROUP BY mehmon_id
                    ) AS t
                )
                ORDER BY jami_sarflagan DESC
                """
            ).fetchall()

        return {
            "kpi": kpi,
            "tur_boyicha": tur_boyicha,
            "qavat_boyicha": qavat_boyicha,
            "usul_boyicha": usul_boyicha,
            "top_mehmonlar": top_mehmonlar,
        }
    except psycopg.Error as exc:
        _handle_pg_error(exc)


# ---------------------------------------------------------------------
# 7. Frontend (oddiy HTML/CSS/JS)
# ---------------------------------------------------------------------
if FRONTEND_DIR.exists():
    app.mount("/static", StaticFiles(directory=str(FRONTEND_DIR)), name="static")


@app.get("/")
def serve_index():
    return FileResponse(FRONTEND_DIR / "index.html")
