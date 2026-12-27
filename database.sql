-- =====================================================================
--  MEHMONXONA BOSHQARUV TIZIMI (Hotel Management System)
--  DBMS: PostgreSQL 13+
--  14- va 15-amaliy mashg'ulotlar uchun (yaxshilangan versiya)
--
--  Ishga tushirish:
--    1) createdb -U postgres mehmonxona_db
--    2) psql -U postgres -d mehmonxona_db -f database.sql
--  Fayl qayta-qayta ishga tushirilishi mumkin (avval hammasini o'chiradi).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. TOZALASH (qayta ishga tushirish uchun)
-- ---------------------------------------------------------------------
DROP VIEW     IF EXISTS v_bron_tafsilot;
DROP VIEW     IF EXISTS v_xonalar_holati;
DROP TABLE    IF EXISTS tolovlar      CASCADE;
DROP TABLE    IF EXISTS bronlar       CASCADE;
DROP TABLE    IF EXISTS xonalar       CASCADE;
DROP TABLE    IF EXISTS mehmonlar     CASCADE;
DROP TABLE    IF EXISTS xona_turlari  CASCADE;
DROP FUNCTION IF EXISTS tezkor_bron(INT, INT, DATE, DATE, NUMERIC, VARCHAR);
DROP FUNCTION IF EXISTS trg_bron_tekshir_hisobla();
DROP FUNCTION IF EXISTS trg_bron_xona_holati();
DROP FUNCTION IF EXISTS trg_tolov_tekshir();
DROP FUNCTION IF EXISTS hisobla_jami_summa(INT, DATE, DATE);

-- ---------------------------------------------------------------------
-- 1. JADVALLAR (3NF)
--    xona_turlari 1 --- * xonalar
--    mehmonlar    1 --- * bronlar * --- 1 xonalar
--    bronlar      1 --- * tolovlar
-- ---------------------------------------------------------------------

-- 1.1 Xona turlari (narx va sig'im xona turiga bog'liq -> alohida jadval -> 3NF)
CREATE TABLE xona_turlari (
    id           SERIAL        PRIMARY KEY,
    nomi         VARCHAR(50)   NOT NULL UNIQUE,
    tavsif       TEXT,
    kunlik_narx  NUMERIC(12,2) NOT NULL CHECK (kunlik_narx > 0),
    sigim        INT           NOT NULL CHECK (sigim BETWEEN 1 AND 10)
);

-- 1.2 Xonalar
CREATE TABLE xonalar (
    id      SERIAL      PRIMARY KEY,
    raqam   VARCHAR(10) NOT NULL UNIQUE,
    qavat   INT         NOT NULL CHECK (qavat BETWEEN 1 AND 30),
    tur_id  INT         NOT NULL REFERENCES xona_turlari(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    holat   VARCHAR(10) NOT NULL DEFAULT 'Bo''sh'
            CHECK (holat IN ('Bo''sh', 'Band', 'Ta''mirda'))
);

-- 1.3 Mehmonlar
CREATE TABLE mehmonlar (
    id             SERIAL       PRIMARY KEY,
    ism            VARCHAR(50)  NOT NULL,
    familiya       VARCHAR(50)  NOT NULL,
    passport       VARCHAR(9)   NOT NULL UNIQUE
                   CHECK (passport ~ '^[A-Z]{2}[0-9]{7}$'),
    telefon        VARCHAR(13)  NOT NULL UNIQUE
                   CHECK (telefon ~ '^\+998[0-9]{9}$'),
    email          VARCHAR(100) UNIQUE
                   CHECK (email IS NULL OR email LIKE '%_@_%._%'),
    royxat_sanasi  TIMESTAMP    NOT NULL DEFAULT NOW()
);

-- 1.4 Bronlar
CREATE TABLE bronlar (
    id            SERIAL        PRIMARY KEY,
    mehmon_id     INT           NOT NULL REFERENCES mehmonlar(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    xona_id       INT           NOT NULL REFERENCES xonalar(id)   ON UPDATE CASCADE ON DELETE RESTRICT,
    kirish_sana   DATE          NOT NULL,
    chiqish_sana  DATE          NOT NULL,
    jami_summa    NUMERIC(14,2) NOT NULL DEFAULT 0 CHECK (jami_summa >= 0),   -- trigger hisoblaydi
    holat         VARCHAR(20)   NOT NULL DEFAULT 'Faol'
                  CHECK (holat IN ('Faol', 'Yakunlangan', 'Bekor qilingan')),
    yaratilgan    TIMESTAMP     NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_sanalar CHECK (chiqish_sana > kirish_sana)
);

-- 1.5 To'lovlar
CREATE TABLE tolovlar (
    id       SERIAL        PRIMARY KEY,
    bron_id  INT           NOT NULL REFERENCES bronlar(id) ON UPDATE CASCADE ON DELETE CASCADE,
    summa    NUMERIC(14,2) NOT NULL CHECK (summa > 0),
    usul     VARCHAR(15)   NOT NULL CHECK (usul IN ('Naqd', 'Karta', 'O''tkazma')),
    sana     TIMESTAMP     NOT NULL DEFAULT NOW()
);

-- Indekslar (JOIN va filtrlash tezligi uchun)
CREATE INDEX idx_xonalar_tur    ON xonalar(tur_id);
CREATE INDEX idx_bronlar_xona   ON bronlar(xona_id, holat);
CREATE INDEX idx_bronlar_mehmon ON bronlar(mehmon_id);
CREATE INDEX idx_tolovlar_bron  ON tolovlar(bron_id);

-- ---------------------------------------------------------------------
-- 2. SAQLANADIGAN FUNKSIYA (Stored Function)
--    Berilgan xona va sanalar uchun jami narxni hisoblaydi.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION hisobla_jami_summa(
    p_xona_id INT, p_kirish DATE, p_chiqish DATE
) RETURNS NUMERIC AS $$
DECLARE
    v_narx NUMERIC;
BEGIN
    IF p_chiqish <= p_kirish THEN
        RAISE EXCEPTION 'Chiqish sanasi kirish sanasidan keyin bo''lishi kerak';
    END IF;

    SELECT t.kunlik_narx INTO v_narx
    FROM xonalar x
    JOIN xona_turlari t ON t.id = x.tur_id
    WHERE x.id = p_xona_id;

    IF v_narx IS NULL THEN
        RAISE EXCEPTION 'Xona topilmadi (id=%)', p_xona_id;
    END IF;

    RETURN v_narx * (p_chiqish - p_kirish);   -- DATE - DATE = kunlar soni
END;
$$ LANGUAGE plpgsql STABLE;

-- ---------------------------------------------------------------------
-- 3. TRIGGERLAR
-- ---------------------------------------------------------------------

-- 3.1 BEFORE trigger (bronlar):
--     a) xona mavjudligi va ta'mirda emasligini tekshiradi (INSERT ham, UPDATE ham)
--     b) sanalar kesishmasligini tekshiradi (ikki marta bron qilishning oldini oladi)
--     c) deadlock oldini olish uchun UPDATE da xonalarni id bo'yicha tartiblab qulflaydi
--     d) jami_summa ni avtomatik hisoblaydi
CREATE OR REPLACE FUNCTION trg_bron_tekshir_hisobla() RETURNS TRIGGER AS $$
DECLARE
    v_xona_holat VARCHAR;
BEGIN
    -- Deadlock oldini olish: xona o'zgarsa ikkala xonani id bo'yicha qulflaymiz
    IF TG_OP = 'UPDATE' AND OLD.xona_id IS DISTINCT FROM NEW.xona_id THEN
        PERFORM 1 FROM xonalar
        WHERE id IN (OLD.xona_id, NEW.xona_id)
        ORDER BY id
        FOR UPDATE;
    END IF;

    -- Bir vaqtda ikki bron tushmasligi uchun maqsad xona qatorini qulflaymiz
    SELECT holat INTO v_xona_holat
    FROM xonalar
    WHERE id = NEW.xona_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Xona topilmadi (id=%)', NEW.xona_id;
    END IF;

    IF NEW.holat = 'Faol' THEN
        -- INSERT da ham, UPDATE (masalan, bekor bronni tiklash yoki xona almashtirish) da ham tekshiradi
        IF v_xona_holat = 'Ta''mirda' AND (
            TG_OP = 'INSERT'
            OR OLD.holat IS DISTINCT FROM 'Faol'
            OR OLD.xona_id IS DISTINCT FROM NEW.xona_id
        ) THEN
            RAISE EXCEPTION 'Xona ta''mirda, bron qilib bo''lmaydi';
        END IF;

        IF EXISTS (
            SELECT 1 FROM bronlar b
            WHERE b.xona_id = NEW.xona_id
              AND b.holat   = 'Faol'
              AND b.id     <> COALESCE(NEW.id, -1)
              AND b.kirish_sana  < NEW.chiqish_sana
              AND b.chiqish_sana > NEW.kirish_sana
        ) THEN
            RAISE EXCEPTION 'Bu xona tanlangan sanalarda allaqachon band qilingan';
        END IF;
    END IF;

    IF NEW.chiqish_sana > NEW.kirish_sana THEN
        NEW.jami_summa := hisobla_jami_summa(NEW.xona_id, NEW.kirish_sana, NEW.chiqish_sana);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER t_bron_tekshir_hisobla
    BEFORE INSERT OR UPDATE ON bronlar
    FOR EACH ROW EXECUTE FUNCTION trg_bron_tekshir_hisobla();

-- 3.2 AFTER trigger (bronlar): xona holatini avtomatik o'zgartiradi
--     INSERT, UPDATE OF holat/xona_id va DELETE ni ham qo'llab-quvvatlaydi
CREATE OR REPLACE FUNCTION trg_bron_xona_holati() RETURNS TRIGGER AS $$
BEGIN
    -- DELETE yoki xona almashtirilgan UPDATE bo'lsa, eski xonani qayta tekshiramiz
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND OLD.xona_id IS DISTINCT FROM NEW.xona_id) THEN
        IF NOT EXISTS (
            SELECT 1 FROM bronlar WHERE xona_id = OLD.xona_id AND holat = 'Faol'
        ) THEN
            UPDATE xonalar SET holat = 'Bo''sh'
            WHERE id = OLD.xona_id AND holat = 'Band';
        END IF;
    END IF;

    -- INSERT yoki UPDATE da yangi xonani tekshiramiz
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        IF NEW.holat = 'Faol' THEN
            UPDATE xonalar SET holat = 'Band'
            WHERE id = NEW.xona_id AND holat <> 'Ta''mirda';
        ELSIF NOT EXISTS (
            SELECT 1 FROM bronlar WHERE xona_id = NEW.xona_id AND holat = 'Faol'
        ) THEN
            UPDATE xonalar SET holat = 'Bo''sh'
            WHERE id = NEW.xona_id AND holat = 'Band';
        END IF;
    END IF;

    RETURN NULL;   -- AFTER trigger natijasi e'tiborga olinmaydi
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER t_bron_xona_holati
    AFTER INSERT OR UPDATE OF holat, xona_id OR DELETE ON bronlar
    FOR EACH ROW EXECUTE FUNCTION trg_bron_xona_holati();

-- 3.3 BEFORE trigger (tolovlar): ortiqcha to'lov va bekor bronga to'lovni taqiqlaydi
--     INSERT hamda UPDATE amallarida ishlaydi
CREATE OR REPLACE FUNCTION trg_tolov_tekshir() RETURNS TRIGGER AS $$
DECLARE
    v_jami      NUMERIC;
    v_holat     VARCHAR;
    v_tolangan  NUMERIC;
BEGIN
    SELECT jami_summa, holat INTO v_jami, v_holat
    FROM bronlar WHERE id = NEW.bron_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Bron topilmadi (id=%)', NEW.bron_id;
    END IF;

    IF v_holat = 'Bekor qilingan' THEN
        RAISE EXCEPTION 'Bekor qilingan bron uchun to''lov qabul qilinmaydi';
    END IF;

    SELECT COALESCE(SUM(summa), 0) INTO v_tolangan
    FROM tolovlar
    WHERE bron_id = NEW.bron_id
      AND id <> COALESCE(NEW.id, -1);

    IF v_tolangan + NEW.summa > v_jami THEN
        RAISE EXCEPTION 'To''lov jami summadan oshib ketdi (jami: %, to''langan: %, yangi: %)',
                        v_jami, v_tolangan, NEW.summa;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER t_tolov_tekshir
    BEFORE INSERT OR UPDATE ON tolovlar
    FOR EACH ROW EXECUTE FUNCTION trg_tolov_tekshir();

-- ---------------------------------------------------------------------
-- 4. TRANZAKSIYA FUNKSIYASI: bron + to'lov bir butun amal sifatida
--    Funksiya ichidagi hamma amal bitta tranzaksiyada bajariladi:
--    xato bo'lsa (kesishgan sana, ortiqcha to'lov, ...) hammasi ROLLBACK.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION tezkor_bron(
    p_mehmon_id INT,
    p_xona_id   INT,
    p_kirish    DATE,
    p_chiqish   DATE,
    p_oldindan  NUMERIC DEFAULT 0,
    p_usul      VARCHAR DEFAULT 'Naqd'
) RETURNS INT AS $$
DECLARE
    v_bron_id INT;
BEGIN
    IF p_oldindan < 0 THEN
        RAISE EXCEPTION 'Oldindan to''lov manfiy bo''lishi mumkin emas';
    END IF;

    INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana)
    VALUES (p_mehmon_id, p_xona_id, p_kirish, p_chiqish)
    RETURNING id INTO v_bron_id;

    IF p_oldindan > 0 THEN
        INSERT INTO tolovlar (bron_id, summa, usul)
        VALUES (v_bron_id, p_oldindan, p_usul);
    END IF;

    RETURN v_bron_id;
END;
$$ LANGUAGE plpgsql;

-- ---------------------------------------------------------------------
-- 5. VIEW'LAR
-- ---------------------------------------------------------------------

-- 5.1 Xonalar holati hisoboti (Interaktiv xaritaning asosiy manbai)
CREATE OR REPLACE VIEW v_xonalar_holati AS
SELECT  x.id            AS xona_id,
        x.raqam         AS xona_raqami,
        x.qavat,
        t.nomi          AS xona_turi,
        t.kunlik_narx,
        t.sigim,
        x.holat,
        b.id            AS bron_id,
        m.ism || ' ' || m.familiya AS hozirgi_mehmon,
        b.kirish_sana,
        b.chiqish_sana
FROM xonalar x
JOIN xona_turlari t ON t.id = x.tur_id
LEFT JOIN LATERAL (
    SELECT * FROM bronlar br
    WHERE br.xona_id = x.id
      AND br.holat = 'Faol'
      AND br.chiqish_sana >= CURRENT_DATE
    ORDER BY br.kirish_sana
    LIMIT 1
) b ON TRUE
LEFT JOIN mehmonlar m ON m.id = b.mehmon_id;

-- 5.2 Bronlar tafsiloti (to'langan summa va qarz bilan)
CREATE OR REPLACE VIEW v_bron_tafsilot AS
SELECT  b.id AS bron_id,
        b.mehmon_id,
        b.xona_id,
        m.ism || ' ' || m.familiya AS mehmon,
        x.raqam AS xona,
        t.nomi  AS xona_turi,
        b.kirish_sana,
        b.chiqish_sana,
        (b.chiqish_sana - b.kirish_sana)         AS kunlar,
        b.jami_summa,
        COALESCE(SUM(p.summa), 0)                AS tolangan,
        b.jami_summa - COALESCE(SUM(p.summa), 0) AS qarz,
        b.holat
FROM bronlar b
JOIN mehmonlar    m ON m.id = b.mehmon_id
JOIN xonalar      x ON x.id = b.xona_id
JOIN xona_turlari t ON t.id = x.tur_id
LEFT JOIN tolovlar p ON p.bron_id = b.id
GROUP BY b.id, b.mehmon_id, b.xona_id, m.ism, m.familiya, x.raqam, t.nomi;

-- ---------------------------------------------------------------------
-- 6. TEST MA'LUMOTLARI
-- ---------------------------------------------------------------------

INSERT INTO xona_turlari (nomi, tavsif, kunlik_narx, sigim) VALUES
('Standart',        'Qulay bir xonali nomer',                 300000, 2),
('Superior',        'Kengaytirilgan nomer, shahar manzarasi', 450000, 2),
('Delyuks',         'Keng nomer, mini-bar va balkon',         700000, 3),
('Oilaviy',         'Ikki xonali oilaviy nomer',              850000, 5),
('Prezident lyuks', 'Eng yuqori darajadagi premium nomer',   1800000, 4);

INSERT INTO xonalar (raqam, qavat, tur_id)
SELECT v.raqam, v.qavat, t.id
FROM (VALUES
    ('101',1,'Standart'), ('102',1,'Standart'), ('103',1,'Standart'),
    ('104',1,'Superior'), ('105',1,'Superior'),
    ('201',2,'Standart'), ('202',2,'Standart'), ('203',2,'Superior'),
    ('204',2,'Superior'), ('205',2,'Oilaviy'),
    ('301',3,'Superior'), ('302',3,'Delyuks'), ('303',3,'Delyuks'),
    ('304',3,'Oilaviy'),  ('305',3,'Oilaviy'),
    ('401',4,'Delyuks'),  ('402',4,'Delyuks'), ('403',4,'Delyuks'),
    ('404',4,'Prezident lyuks'), ('405',4,'Prezident lyuks')
) AS v(raqam, qavat, tur)
JOIN xona_turlari t ON t.nomi = v.tur
ORDER BY v.qavat, v.raqam;

INSERT INTO mehmonlar (ism, familiya, passport, telefon, email) VALUES
('Aziz',     'Karimov',    'AA1234567', '+998901112233', 'aziz.karimov@mail.uz'),
('Malika',   'Yusupova',   'AB2345678', '+998902223344', 'malika.y@mail.uz'),
('Jasur',    'Toshmatov',  'AC3456789', '+998903334455', 'jasur.t@mail.uz'),
('Dilnoza',  'Rahimova',   'AD4567890', '+998904445566', NULL),
('Sardor',   'Aliyev',     'AE5678901', '+998905556677', 'sardor.a@mail.uz'),
('Nigora',   'Ergasheva',  'AF6789012', '+998906667788', 'nigora.e@mail.uz'),
('Bobur',    'Mirzayev',   'AG7890123', '+998907778899', NULL),
('Zilola',   'Saidova',    'AH8901234', '+998908889900', 'zilola.s@mail.uz');

-- Bronlar (triggerlar jami_summa ni hisoblaydi va xona holatini yangilaydi)
INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana, holat)
SELECT v.mehmon_id, x.id, CURRENT_DATE + v.k, CURRENT_DATE + v.c, v.holat
FROM (VALUES
    (1,  1, '101', -2,  3, 'Faol'),
    (2,  2, '102', -1,  2, 'Faol'),
    (3,  3, '203',  0,  4, 'Faol'),
    (4,  4, '305', -3,  1, 'Faol'),
    (5,  5, '401',  1,  5, 'Faol'),
    (6,  6, '204', -10, -7, 'Yakunlangan'),
    (7,  7, '103', -15, -12,'Yakunlangan'),
    (1,  8, '302', -20, -18,'Yakunlangan'),
    (8,  9, '105', -6,  -4, 'Bekor qilingan'),
    (2, 10, '402',  2,  6,  'Faol'),
    (5, 11, '303', -5,  -1, 'Yakunlangan')
) AS v(mehmon_id, n, raqam, k, c, holat)
JOIN xonalar x ON x.raqam = v.raqam
ORDER BY v.n;

-- To'lovlar (jami summaning bir qismi yoki to'liqi)
INSERT INTO tolovlar (bron_id, summa, usul)
SELECT id, ROUND(jami_summa * 0.5, 2), 'Karta'
FROM bronlar WHERE holat = 'Faol' AND id IN (1, 2, 5);

INSERT INTO tolovlar (bron_id, summa, usul)
SELECT id, jami_summa, 'Naqd'
FROM bronlar WHERE holat = 'Yakunlangan';

INSERT INTO tolovlar (bron_id, summa, usul)
SELECT id, ROUND(jami_summa * 0.3, 2), 'O''tkazma'
FROM bronlar WHERE id = 4;

-- Bitta xonani ta'mirga qo'yamiz (xaritada kulrang/sariq ko'rinadi)
UPDATE xonalar SET holat = 'Ta''mirda' WHERE raqam = '205';

-- ---------------------------------------------------------------------
-- 7. TEKSHIRISH UCHUN SO'ROVLAR (himoya paytida qo'lda ishga tushirish mumkin)
-- ---------------------------------------------------------------------

-- 7.1 VIEW: xonalar holati
-- SELECT * FROM v_xonalar_holati ORDER BY qavat, xona_raqami;

-- 7.2 VIEW: bronlar tafsiloti
-- SELECT * FROM v_bron_tafsilot ORDER BY bron_id;

-- 7.3 Tahliliy so'rov: JOIN + GROUP BY (xona turlari bo'yicha daromad va bronlar soni)
-- SELECT t.nomi AS xona_turi,
--        COUNT(DISTINCT b.id)      AS bronlar_soni,
--        COALESCE(SUM(p.summa), 0) AS jami_daromad
-- FROM xona_turlari t
-- LEFT JOIN xonalar x  ON x.tur_id  = t.id
-- LEFT JOIN bronlar b  ON b.xona_id = x.id AND b.holat <> 'Bekor qilingan'
-- LEFT JOIN tolovlar p ON p.bron_id = b.id
-- GROUP BY t.nomi
-- ORDER BY jami_daromad DESC;

-- 7.4 Tahliliy so'rov: Subquery (o'rtachadan ko'p sarflagan mehmonlar)
-- SELECT m.ism, m.familiya, SUM(b.jami_summa) AS sarflagan
-- FROM mehmonlar m
-- JOIN bronlar b ON b.mehmon_id = m.id AND b.holat <> 'Bekor qilingan'
-- GROUP BY m.id, m.ism, m.familiya
-- HAVING SUM(b.jami_summa) > (
--     SELECT AVG(mehmon_jami) FROM (
--         SELECT SUM(jami_summa) AS mehmon_jami
--         FROM bronlar WHERE holat <> 'Bekor qilingan'
--         GROUP BY mehmon_id
--     ) AS t
-- )
-- ORDER BY sarflagan DESC;

-- 7.5 Saqlanadigan funksiya: 5 kunlik narx (101-xona)
-- SELECT hisobla_jami_summa(1, CURRENT_DATE + 10, CURRENT_DATE + 15);

-- 7.6 TRANZAKSIYA namunasi: muvaffaqiyatli -> COMMIT
-- BEGIN;
--   SELECT tezkor_bron(6, 7, CURRENT_DATE + 10, CURRENT_DATE + 13, 200000, 'Karta');
-- COMMIT;

-- 7.7 TRANZAKSIYA namunasi: xato -> ROLLBACK (kesishgan sana, 101-xona band)
-- BEGIN;
--   SELECT tezkor_bron(6, 1, CURRENT_DATE, CURRENT_DATE + 2, 100000, 'Naqd');
-- ROLLBACK;

-- 7.8 CHECK cheklovi isboti (chk_sanalar): kirish sanasidan oldingi chiqish sanasi
-- INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana)
-- VALUES (1, 8, CURRENT_DATE + 5, CURRENT_DATE + 3);

-- 7.9 TRIGGER isboti: ortiqcha to'lov (t_tolov_tekshir) va band xonani bron qilish (t_bron_tekshir_hisobla)
-- INSERT INTO tolovlar (bron_id, summa, usul) VALUES (1, 99999999, 'Naqd');
-- INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana)
-- VALUES (6, 1, CURRENT_DATE, CURRENT_DATE + 2);

-- =====================================================================
--  database.sql tugadi
-- =====================================================================
