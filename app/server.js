const http = require('http');
const mysql = require('mysql2/promise');

const pool = mysql.createPool({
  host: '127.0.0.1', port: 13306, user: 'root', password: 'labpass',
  database: 'labdb', connectionLimit: 20, waitForConnections: true, queueLimit: 0,
});

const TABLE = process.env.TABLE || 'tb_growth';

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  try {
    if (url.pathname === '/select') {
      const uid = Number(url.searchParams.get('user') || 500);
      const [rows] = await pool.query(
        `SELECT id, reg_dt, content FROM ${TABLE}
         WHERE user_id = ? AND status_cd = 'S03'
           AND reg_dt BETWEEN '2024-06-01' AND '2025-06-01'
         ORDER BY reg_dt DESC LIMIT 50`, [uid]);
      res.writeHead(200, {'Content-Type':'application/json'});
      return res.end(JSON.stringify({n: rows.length}));
    }
    // 실무 P3 재현용 조회. mode=legacy 는 세 원인이 동시에 걸린 상태,
    // mode=tuned 는 형변환과 인덱스를 고친 상태. 인덱스 구성은 시나리오 스크립트가 바꾼다.
    if (url.pathname === '/api/records') {
      const mode = url.searchParams.get('mode') || 'legacy';
      const param = mode === 'legacy' ? 500 : '500';
      const [rows] = await pool.query(
        `SELECT r.record_id, r.reg_dt, r.content, u.user_name,
                (SELECT COUNT(*) FROM tb_detail d WHERE d.record_id = r.record_id) AS detail_cnt
         FROM tb_record r
         JOIN tb_user u ON u.user_id = r.user_id
         WHERE r.ref_no = ? AND r.status_cd = 'S03'
           AND r.reg_dt BETWEEN '2024-06-01' AND '2025-06-01'
         ORDER BY r.reg_dt DESC LIMIT 50`, [param]);
      res.writeHead(200, {'Content-Type':'application/json'});
      return res.end(JSON.stringify({n: rows.length}));
    }

    if (url.pathname === '/update') {
      const uid = Number(url.searchParams.get('user') || 500);
      const conn = await pool.getConnection();
      try {
        await conn.query('SET SESSION innodb_lock_wait_timeout=5');
        await conn.beginTransaction();
        const [r] = await conn.query(
          `UPDATE ${TABLE} SET upd_cnt = upd_cnt + 1
           WHERE status_cd = 'S01' AND user_id = ?`, [uid]);
        await conn.commit();
        res.writeHead(200, {'Content-Type':'application/json'});
        return res.end(JSON.stringify({affected: r.affectedRows}));
      } catch (e) {
        try { await conn.rollback(); } catch (_) {}
        res.writeHead(503, {'Content-Type':'application/json'});
        return res.end(JSON.stringify({error: e.code || String(e)}));
      } finally { conn.release(); }
    }
    res.writeHead(404); res.end();
  } catch (e) {
    res.writeHead(500, {'Content-Type':'application/json'});
    res.end(JSON.stringify({error: e.code || String(e)}));
  }
});
server.listen(8088, () => console.log('listening 8088, table=' + TABLE));
