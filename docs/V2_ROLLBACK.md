# Shade v2: откат (rollback)

Мост v1→v2 и сервер v1 удалены. Возврата аккаунтов на v1 (guard-off) и отката
prepared-аккаунтов больше нет: откатывается только хранилище v2 и код v2.
История миграции: `docs/archive/V1_TO_V2_MIGRATION.md`.

Перенесённые из v1 аккаунты (`legacy: true`) грузятся из собственных
неизменяемых корней снапшота; вход исходным RSA-ключом и их каталоги работают
без v1-источника (`server/test/legacy-restart.test.mjs`).

## 1. Откат без потери новых сообщений (replay-restore)

Восстановление старого бэкапа с переносом более нового живого состояния.
Движок `server/multidevice/rollback-journal.mjs` сливает снапшоты:

- очереди: живые записи приоритетны; записи из бэкапа восстанавливаются,
  только если живые реестры не доказывают пост-бэкап ACK/retract/revocation;
- receipts/delivery/retractions: объединение с приоритетом живого состояния
  (конфликт digest — fail closed);
- каталоги устройств: более новая цепочка сохраняется, только если она
  продолжает цепочку бэкапа; после слияния вся цепочка перепроверяется.

Процедура (сервис `shade-alpha` остановлен):
```bash
systemctl stop shade-alpha
node server/tools/v2-backup.mjs replay-restore \
  --target <v2-dir> --backup <старый device-v2.enc или его каталог> --confirm
systemctl start shade-alpha
curl -fsS http://127.0.0.1:3101/api/health
```
CLI сначала делает бэкап текущего снапшота в
`<v2-dir>/rollback-backups/<stamp>-pre-replay/`, затем атомарно сохраняет результат.
Любой конфликт abort-ит операцию **без изменения target**.

Разовый бэкап: `node server/tools/v2-backup.mjs checkpoint --target <v2-dir> --out <dir>`.
`ALPHA_CHECKPOINT_DIR` (+ `ALPHA_CHECKPOINT_KEEP`, по умолчанию 20) включает
скользящие checkpoints каждого сохранённого снапшота.

Покрыто тестами `server/test/rollback-journal.test.mjs`.

### Ограничения

- Если живой снапшот нечитаем, replay невозможен: остаётся snapshot-restore с
  потерей пост-бэкап очередей с relay (локальные копии на устройствах целы).
- Replay не отменяет намеренные действия после бэкапа (ACK/retract применяются).
- У устройств, добавленных после точки бэкапа, мог истечь lease.

## 2. Прямой snapshot-restore (только если replay невозможен)

```bash
systemctl stop shade-alpha
bash deploy/staging/rollback-v2.sh snapshot-restore <backup-device-v2.enc> <v2-dir>
systemctl start shade-alpha
```
Сообщения, поставленные в очередь после точки бэкапа, теряются с relay;
устройства, добавленные после неё, теряют членство. Genesis неизменяем.

## 3. Откат кода v2 (без данных)

Переключить symlink `current` на предыдущий релиз и перезапустить службу.
Не подменять текущие данные старой базой. Релиз до удаления моста стартует с
перенесёнными аккаунтами только с `ALPHA_V1_DATA_DIR`.

## 4. Что откатить НЕЛЬЗЯ

- Изменить genesis / заменить якорь аккаунта.
- «Вернуть» приватные ключи, утраченные устройством.
- Откатить уже расшифрованную/удалённую локальную историю.
- Автоматически откатывать production без контрольных точек и разрешения.
