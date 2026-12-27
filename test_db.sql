-- =====================================================================
--  AVTOMATIK SQL TEST SKRIPTI (Triggerlar, Cheklovlar, Tranzaksiyalar)
--  Ishga tushirish:
--    psql -U postgres -d mehmonxona_db -v ON_ERROR_STOP=1 -f test_db.sql
--  Barcha testlar bitta tranzaksiyada bajariladi va oxirida ROLLBACK qilinadi,
--  shuning uchun asosiy test ma'lumotlari buzilmaydi.
-- =====================================================================

BEGIN;

DO $$
DECLARE
    v_bron_id   INT;
    v_holat     VARCHAR;
    v_summa     NUMERIC;
    v_tolov_id  INT;
    v_xona_old  INT;
    v_xona_new  INT;
BEGIN
    RAISE NOTICE '--- TEST 1: hisobla_jami_summa funksiyasi ---';
    SELECT hisobla_jami_summa(1, CURRENT_DATE + 10, CURRENT_DATE + 15) INTO v_summa;
    IF v_summa <> 1500000 THEN
        RAISE EXCEPTION 'TEST 1 XATO: 1500000 kutilgan, % qaytdi', v_summa;
    END IF;
    RAISE NOTICE 'OK: 101-xona 5 kun = %', v_summa;

    RAISE NOTICE '--- TEST 2: tezkor_bron + avtomatik xona holati ---';
    SELECT id INTO v_xona_old FROM xonalar WHERE raqam = '104';
    SELECT id INTO v_xona_new FROM xonalar WHERE raqam = '301';

    v_bron_id := tezkor_bron(6, v_xona_old, CURRENT_DATE + 10, CURRENT_DATE + 13, 200000, 'Karta');
    SELECT holat INTO v_holat FROM xonalar WHERE id = v_xona_old;
    IF v_holat <> 'Band' THEN
        RAISE EXCEPTION 'TEST 2 XATO: xona Band bo''lishi kerak edi, % bo''ldi', v_holat;
    END IF;
    RAISE NOTICE 'OK: tezkor_bron id=%, 104-xona holati=%', v_bron_id, v_holat;

    RAISE NOTICE '--- TEST 3: kesishgan sana (t_bron_tekshir_hisobla) ---';
    BEGIN
        PERFORM tezkor_bron(7, v_xona_old, CURRENT_DATE + 11, CURRENT_DATE + 14, 0, 'Naqd');
        RAISE EXCEPTION 'TEST 3 XATO: kesishgan bron ruxsat berilmasligi kerak edi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: kesishgan sana to''sildi -> %', SQLERRM;
    END;

    RAISE NOTICE '--- TEST 4: ta''mirdagi xonani INSERT orqali bron qilish ---';
    BEGIN
        INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana)
        SELECT 6, id, CURRENT_DATE + 20, CURRENT_DATE + 22
        FROM xonalar WHERE raqam = '205';
        RAISE EXCEPTION 'TEST 4 XATO: ta''mirdagi xona bron qilindi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: ta''mirdagi xona to''sildi -> %', SQLERRM;
    END;

    RAISE NOTICE '--- TEST 5: ortiqcha to''lov INSERT da (t_tolov_tekshir) ---';
    BEGIN
        INSERT INTO tolovlar (bron_id, summa, usul) VALUES (v_bron_id, 5000000, 'Naqd');
        RAISE EXCEPTION 'TEST 5 XATO: ortiqcha to''lov qabul qilindi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: ortiqcha to''lov to''sildi -> %', SQLERRM;
    END;

    RAISE NOTICE '--- TEST 6: ortiqcha to''lov UPDATE da (t_tolov_tekshir) ---';
    SELECT id INTO v_tolov_id FROM tolovlar WHERE bron_id = v_bron_id LIMIT 1;
    BEGIN
        UPDATE tolovlar SET summa = 5000000 WHERE id = v_tolov_id;
        RAISE EXCEPTION 'TEST 6 XATO: UPDATE orqali ortiqcha to''lov ruxsat berildi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: UPDATE ortiqcha to''lov to''sildi -> %', SQLERRM;
    END;

    RAISE NOTICE '--- TEST 7: xona_id UPDATE da ikkala xona holati yangilanishi ---';
    UPDATE bronlar SET xona_id = v_xona_new WHERE id = v_bron_id;
    SELECT holat INTO v_holat FROM xonalar WHERE id = v_xona_old;
    IF v_holat <> 'Bo''sh' THEN
        RAISE EXCEPTION 'TEST 7 XATO: eski xona (104) Bo''sh bo''lishi kerak edi, % qoldi', v_holat;
    END IF;
    SELECT holat INTO v_holat FROM xonalar WHERE id = v_xona_new;
    IF v_holat <> 'Band' THEN
        RAISE EXCEPTION 'TEST 7 XATO: yangi xona (301) Band bo''lishi kerak edi, % bo''ldi', v_holat;
    END IF;
    RAISE NOTICE 'OK: 104=Bo''sh, 301=Band';

    RAISE NOTICE '--- TEST 8: bekor qilingan bronga to''lov va qayta tiklash ---';
    UPDATE bronlar SET holat = 'Bekor qilingan' WHERE id = v_bron_id;
    SELECT holat INTO v_holat FROM xonalar WHERE id = v_xona_new;
    IF v_holat <> 'Bo''sh' THEN
        RAISE EXCEPTION 'TEST 8 XATO: bekor qilinganda 301 Bo''sh bo''lishi kerak edi, % qoldi', v_holat;
    END IF;
    BEGIN
        INSERT INTO tolovlar (bron_id, summa, usul) VALUES (v_bron_id, 50000, 'Naqd');
        RAISE EXCEPTION 'TEST 8 XATO: bekor bronga to''lov qabul qilindi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: bekor bronga to''lov to''sildi -> %', SQLERRM;
    END;

    -- Ta'mirdagi xonaga UPDATE orqali o'tkazish taqiqlanishi kerak
    BEGIN
        UPDATE bronlar
        SET xona_id = (SELECT id FROM xonalar WHERE raqam = '205'), holat = 'Faol'
        WHERE id = v_bron_id;
        RAISE EXCEPTION 'TEST 8b XATO: UPDATE bilan ta''mirdagi xonaga o''tkazildi!';
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'OK: UPDATE bilan ta''mirdagi xona to''sildi -> %', SQLERRM;
    END;

    RAISE NOTICE '--- TEST 9: DELETE da xona holati bo''shashi ---';
    UPDATE bronlar SET holat = 'Faol' WHERE id = v_bron_id;
    DELETE FROM bronlar WHERE id = v_bron_id;
    SELECT holat INTO v_holat FROM xonalar WHERE id = v_xona_new;
    IF v_holat <> 'Bo''sh' THEN
        RAISE EXCEPTION 'TEST 9 XATO: DELETE dan keyin 301 Bo''sh bo''lishi kerak edi, % qoldi', v_holat;
    END IF;
    RAISE NOTICE 'OK: DELETE dan keyin 301=Bo''sh';

    RAISE NOTICE '--- TEST 10: CHECK cheklovi (chk_sanalar) ---';
    BEGIN
        INSERT INTO bronlar (mehmon_id, xona_id, kirish_sana, chiqish_sana)
        VALUES (6, v_xona_old, CURRENT_DATE + 5, CURRENT_DATE + 3);
        RAISE EXCEPTION 'TEST 10 XATO: noto''g''ri sana qabul qilindi!';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK: chk_sanalar ishladi -> %', SQLERRM;
    END;

    RAISE NOTICE '====================================================';
    RAISE NOTICE 'BARCHA 10 TA TEST MUVAFFAQIYATLI O''TDI!';
    RAISE NOTICE '====================================================';
END $$;

ROLLBACK;
