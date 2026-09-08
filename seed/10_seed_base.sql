-- 사용자 1,000명
INSERT INTO tb_user (user_id, user_name, dept_cd)
WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM n WHERE x < 1000)
SELECT x, CONCAT('user_', x), CONCAT('D', LPAD(x % 20, 3, '0')) FROM n;

-- 숫자 생성용 헬퍼 (10만 행)
DROP TABLE IF EXISTS tb_num;
CREATE TABLE tb_num (n INT PRIMARY KEY) ENGINE=InnoDB;
INSERT INTO tb_num (n)
WITH RECURSIVE s(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM s WHERE x < 100000)
SELECT x FROM s;
