#!/usr/bin/env sh
set -eu

: "${DATABASE_URL:?必须通过环境变量提供 DATABASE_URL}"
BACKUP_DIR="${BACKUP_DIR:-./backups}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
ATTACHMENT_DIR="${LUMEN_FEEDBACK_ATTACHMENT_DIR:-}"
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"

case "$RETENTION_DAYS" in
  ''|*[!0-9]*)
    echo "RETENTION_DAYS 必须是非负整数。" >&2
    exit 1
    ;;
esac

umask 077
mkdir -p "$BACKUP_DIR"
if [ -n "$ATTACHMENT_DIR" ] && [ ! -d "$ATTACHMENT_DIR" ]; then
  echo "配置的反馈附件目录不存在，备份已停止。" >&2
  exit 1
fi
database_tmp="$(mktemp "$BACKUP_DIR/.lumen-postgres-$timestamp.XXXXXX")"
database_target="$BACKUP_DIR/lumen-postgres-$timestamp.dump"
attachment_tmp=""

# 任何一步失败都清理未完成文件，避免后续备份任务把临时产物当成有效备份。
cleanup() {
  rm -f "$database_tmp"
  if [ -n "$attachment_tmp" ]; then
    rm -f "$attachment_tmp"
  fi
}
trap cleanup EXIT HUP INT TERM

# custom 格式便于按表恢复；临时文件完成后再重命名，避免上传半截备份。
PGDATABASE="$DATABASE_URL" pg_dump --format=custom --no-owner --file="$database_tmp"
# 硬链接发布在同一文件系统内原子且拒绝覆盖；同秒重复运行不能替换已有备份。
ln "$database_tmp" "$database_target"
rm -f "$database_tmp"

if [ -n "$ATTACHMENT_DIR" ] && [ -d "$ATTACHMENT_DIR" ]; then
  attachment_tmp="$(mktemp "$BACKUP_DIR/.lumen-feedback-$timestamp.XXXXXX")"
  attachment_target="$BACKUP_DIR/lumen-feedback-$timestamp.tar.gz"
  tar -C "$ATTACHMENT_DIR" -czf "$attachment_tmp" .
  ln "$attachment_tmp" "$attachment_target"
  rm -f "$attachment_tmp"
fi

find "$BACKUP_DIR" -maxdepth 1 -type f \( -name 'lumen-postgres-*.dump' -o -name 'lumen-feedback-*.tar.gz' \) -mtime "+$RETENTION_DAYS" -delete
trap - EXIT HUP INT TERM
if [ -n "$ATTACHMENT_DIR" ]; then
  echo "Lumen 数据库与反馈附件备份完成：$timestamp"
else
  echo "Lumen 数据库备份完成（未配置附件目录）：$timestamp"
fi
