-- =====================================================================
--  HIMOYA UCHUN QO'SHIMCHA TAHLILIY SO'ROVLAR
--  (psql -U postgres -d mehmonxona_db -f queries_himoya.sql)
-- =====================================================================

-- 1. Qavatlar bo'yicha xonalar holati (bandlik statistikasi)
SELECT qavat,
       COUNT(*)                                      AS jami_xona,
       COUNT(*) FILTER (WHERE holat = 'Bo''sh')      AS bosh,
       COUNT(*) FILTER (WHERE holat = 'Band')        AS band,
       COUNT(*) FILTER (WHERE holat = 'Ta''mirda')   AS tamirda,
       ROUND(
           100.0 * COUNT(*) FILTER (WHERE holat = 'Band') / NULLIF(COUNT(*), 0),
           1
       )                                             AS bandlik_foizi
FROM xonalar
GROUP BY qavat
ORDER BY qavat;

-- 2. Xona turlari bo'yicha daromad, kutilayotgan tushum va qarzdorlik
--    (v_bron_tafsilot bilan birlashtirish orqali to'lovlar soni tufayli
--     summalar ikki marta sanalishining oldi olinadi; Prezident lyuks ham chiqadi)
SELECT t.nomi                                AS xona_turi,
       COUNT(b.bron_id)                      AS bronlar_soni,
       COALESCE(SUM(b.jami_summa), 0)        AS jami_hisoblangan,
       COALESCE(SUM(b.tolangan), 0)          AS amalda_tolangan,
       COALESCE(SUM(b.qarz), 0)              AS jami_qarz
FROM xona_turlari t
LEFT JOIN v_bron_tafsilot b
       ON b.xona_turi = t.nomi AND b.holat <> 'Bekor qilingan'
GROUP BY t.id, t.nomi
ORDER BY amalda_tolangan DESC, t.kunlik_narx;

-- 3. To'lov usullari bo'yicha tushum ulushi (Window function)
SELECT usul,
       COUNT(*)                                                AS tolovlar_soni,
       SUM(summa)                                              AS jami_summa,
       ROUND(100.0 * SUM(summa) / SUM(SUM(summa)) OVER (), 1)  AS ulush_foiz
FROM tolovlar
GROUP BY usul
ORDER BY jami_summa DESC;

-- 4. Qarzdorligi bor faol bronlar ro'yxati
SELECT bron_id, mehmon, xona, xona_turi,
       kirish_sana, chiqish_sana,
       jami_summa, tolangan, qarz
FROM v_bron_tafsilot
WHERE holat = 'Faol' AND qarz > 0
ORDER BY qarz DESC;

-- 5. Berilgan sanalar oralig'ida BO'SH bo'lgan xonalar (masalan, +1..+4 kun)
--    Bu so'rov backend qidiruvida ham ishlatiladi
SELECT x.id, x.raqam, x.qavat, t.nomi AS xona_turi,
       t.kunlik_narx, t.sigim,
       hisobla_jami_summa(x.id, CURRENT_DATE + 1, CURRENT_DATE + 4) AS taxminiy_narx
FROM xonalar x
JOIN xona_turlari t ON t.id = x.tur_id
WHERE x.holat <> 'Ta''mirda'
  AND NOT EXISTS (
      SELECT 1 FROM bronlar b
      WHERE b.xona_id = x.id
        AND b.holat = 'Faol'
        AND b.kirish_sana < CURRENT_DATE + 4
        AND b.chiqish_sana > CURRENT_DATE + 1
  )
ORDER BY x.qavat, x.raqam;

-- 6. O'rtachadan ko'p sarflagan TOP mehmonlar (Subquery + HAVING)
SELECT m.ism, m.familiya, m.telefon,
       COUNT(b.id)        AS bronlar_soni,
       SUM(b.jami_summa)  AS jami_sarflagan
FROM mehmonlar m
JOIN bronlar b ON b.mehmon_id = m.id AND b.holat <> 'Bekor qilingan'
GROUP BY m.id, m.ism, m.familiya, m.telefon
HAVING SUM(b.jami_summa) > (
    SELECT AVG(mehmon_jami)
    FROM (
        SELECT SUM(jami_summa) AS mehmon_jami
        FROM bronlar
        WHERE holat <> 'Bekor qilingan'
        GROUP BY mehmon_id
    ) s
)
ORDER BY jami_sarflagan DESC;

-- 7. Eng ko'p band bo'lgan xonalar reytingi (DENSE_RANK)
SELECT x.raqam,
       t.nomi AS xona_turi,
       COALESCE(SUM(b.chiqish_sana - b.kirish_sana), 0) AS jami_tun,
       COUNT(b.id)                                      AS bronlar_soni,
       DENSE_RANK() OVER (
           ORDER BY COALESCE(SUM(b.chiqish_sana - b.kirish_sana), 0) DESC
       )                                                AS orin
FROM xonalar x
JOIN xona_turlari t ON t.id = x.tur_id
LEFT JOIN bronlar b ON b.xona_id = x.id AND b.holat <> 'Bekor qilingan'
GROUP BY x.id, x.raqam, t.nomi
ORDER BY orin, x.raqam;
