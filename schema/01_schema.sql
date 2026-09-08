-- 실무 사례(코어 조회 API) 구조를 축약해 재현
-- tb_record : 데이터가 누적되는 이력 테이블 (조회 대상)
-- tb_user   : 조인 대상 마스터
-- tb_detail : SELECT 절 상관 서브쿼리 대상

DROP TABLE IF EXISTS tb_detail;
DROP TABLE IF EXISTS tb_record;
DROP TABLE IF EXISTS tb_user;

CREATE TABLE tb_user (
  user_id    BIGINT       NOT NULL PRIMARY KEY,
  user_name  VARCHAR(50)  NOT NULL,
  dept_cd    VARCHAR(10)  NOT NULL
) ENGINE=InnoDB;

CREATE TABLE tb_record (
  record_id  BIGINT       NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id    BIGINT       NOT NULL,
  status_cd  VARCHAR(10)  NOT NULL,   -- 동등 조건. 의도적으로 VARCHAR (형변환 실험용)
  reg_dt     DATETIME     NOT NULL,   -- 범위 조건
  content    VARCHAR(200) NOT NULL
) ENGINE=InnoDB;

CREATE TABLE tb_detail (
  detail_id  BIGINT       NOT NULL AUTO_INCREMENT PRIMARY KEY,
  record_id  BIGINT       NOT NULL,
  detail_val VARCHAR(100) NOT NULL
) ENGINE=InnoDB;

-- 초기 상태: PK 외 인덱스 없음 (P2 재현용) → 시나리오별로 추가/삭제
