#!/bin/bash
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }
MN() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }
ANALYZE() { echo "  $(MN "EXPLAIN ANALYZE $1;" | head -1 | sed 's/\\n.*//')"; }

echo "############################################################"
echo "# 시나리오 3. 파라미터 타입 불일치로 인한 인덱스 무효화"
echo "# tb_ref.ref_no 는 VARCHAR(20), 값은 0 패딩된 숫자 문자열"
echo "############################################################"
echo
echo "--- [정상] 문자열로 비교: ref_no = '000001234567' ---"
M "EXPLAIN SELECT id, payload FROM tb_ref WHERE ref_no = '000001234567';" | sed 's/\t/ | /g'
MN "EXPLAIN ANALYZE SELECT id, payload FROM tb_ref WHERE ref_no = '000001234567';" | tr '\t' ' ' | head -1
echo
echo "--- [무효화] 숫자로 비교: ref_no = 1234567 ---"
M "EXPLAIN SELECT id, payload FROM tb_ref WHERE ref_no = 1234567;" | sed 's/\t/ | /g'
MN "EXPLAIN ANALYZE SELECT id, payload FROM tb_ref WHERE ref_no = 1234567;" | tr '\t' ' ' | head -1

echo
echo "############################################################"
echo "# 시나리오 4. SELECT 절 상관 서브쿼리 대 INNER JOIN"
echo "# 대상: user_id 1~10 (약 5만 행)"
echo "############################################################"
SUB="SELECT COUNT(*) FROM (SELECT r.record_id, (SELECT d.detail_val FROM tb_detail d WHERE d.record_id = r.record_id LIMIT 1) AS dv FROM tb_record r WHERE r.user_id BETWEEN 1 AND 10) t"
JOI="SELECT COUNT(*) FROM (SELECT r.record_id, d.detail_val AS dv FROM tb_record r JOIN tb_detail d ON d.record_id = r.record_id WHERE r.user_id BETWEEN 1 AND 10) t"
echo
echo "--- [A] 상관 서브쿼리 ---"
M "EXPLAIN $SUB;" | sed 's/\t/ | /g'
MN "EXPLAIN ANALYZE $SUB;" | tr '\t' ' ' | head -1
echo
echo "--- [B] INNER JOIN ---"
M "EXPLAIN $JOI;" | sed 's/\t/ | /g'
MN "EXPLAIN ANALYZE $JOI;" | tr '\t' ' ' | head -1
