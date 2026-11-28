-- MB1441: optional per-channel filters for automatic RSS announcements.
-- Existing subscriptions and their polling history are left intact.
CREATE TABLE IF NOT EXISTS `RSS_EXCLUSION` (
  `id_rss_exclusion`  INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `id_channel`        BIGINT UNSIGNED NOT NULL,
  `pattern`           VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  PRIMARY KEY (`id_rss_exclusion`),
  KEY `idx_rss_exclusion_channel_id` (`id_channel`, `id_rss_exclusion`),
  CONSTRAINT `fk_rss_exclusion_channel`
    FOREIGN KEY (`id_channel`) REFERENCES `CHANNEL` (`id_channel`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='Per-channel RSS announcement exclusion regexps (MB1441)';
