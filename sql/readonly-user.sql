-- Soul Evolution Lab: tạo tài khoản MySQL chỉ đọc cho SoulCore (Q16, Q26, L7).
-- Chủ sở hữu chạy file này MỘT LẦN bằng tài khoản root MySQL trong Docker của soul-core.
-- Thay <MAT_KHAU_NGAU_NHIEN_DAI> bằng mật khẩu ngẫu nhiên dài, rồi lưu vào ~/.soul-lab/secrets/mysql-ro.cnf (chmod 600).
--
-- Lưu ý:
-- - KHÔNG cấp bảng `memories`, `device_actions`, bảng bí mật/connector.
-- - Với `conversation_turns`, KHÔNG cấp cột `context` (chứa ký ức đã nạp vào lượt).
-- - Nếu tên cột `conversation_turns` khác trên bản DB của bạn, chạy `SHOW COLUMNS FROM soulcore.conversation_turns;` trước.

CREATE USER IF NOT EXISTS 'soullab_ro'@'%' IDENTIFIED BY '<MAT_KHAU_NGAU_NHIEN_DAI>'
  WITH MAX_USER_CONNECTIONS 3;

GRANT SELECT (
    id,
    conversation_id,
    request_id,
    input,
    output,
    status,
    provider,
    model,
    error,
    elapsed_ms,
    created_at,
    finished_at,
    path,
    timings,
    model_started_at
) ON soulcore.conversation_turns TO 'soullab_ro'@'%';

GRANT SELECT ON soulcore.model_usage            TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.tool_calls             TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.research_calls         TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.experience_events      TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.memory_candidates      TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_cases       TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_runs        TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_events      TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.evolution_entries      TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.evolution_entry_events TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.understand_runs        TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.curator_runs           TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.memory_resolutions     TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.turn_steps             TO 'soullab_ro'@'%';

FLUSH PRIVILEGES;
