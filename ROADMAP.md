# План NEST

## v0.8 — надёжность
- [x] Восстановление копий без перезаписи
- [x] Защита редактора, устаревших изменений, повторного сохранения
- [x] Обработка ошибок связи, очередь и конфликты
- [x] Автоматические регрессионные тесты логики
- [ ] Приёмка на двух iPhone и Mac; проверка действующих политик/RPC Supabase и уведомлений

## v0.9 — удобство и производительность
- [x] Поиск, календарь, списки, адаптивность, защита синхронизации и согласованная оболочка PWA (кандидат).
- [ ] Браузерная приёмка, проверка уведомлений и часовых поясов, нагрузка и обновление установленной PWA.
- Ревизия календаря, задач, списков, поиска, мобильного интерфейса.
- Проверка уведомлений, повторений, часовых поясов.
- Проверка поведения PWA при обновлении, перезапуске, офлайн-режиме и большом объёме данных.
- Не добавлять необязательные функции до приёмки надёжности.

## v1.0 — стабильная версия
- [x] RC1: код, расширенные регрессии, read-only аудит и инструкция приёмки.
- [ ] Единая приёмка и подтверждение стабильного релиза.
- Комплексный регрессионный аудит; приёмка двух пользователей.
- Документация, экспорт и восстановление, сценарий отката.
- После каждого крупного этапа актуализировать PROJECT_STATUS.md, ROADMAP.md, CHANGELOG.md и TESTING.md.

## v1.1 — NEST for iPhone
- Native SwiftUI companion, Home Screen/Lock Screen widgets, quick actions and Siri; existing Supabase and PWA retained.
- Native signing and device acceptance; see [APPLE_INTEGRATION.md](APPLE_INTEGRATION.md).

## v1.2 — NEST for Apple Watch
- watchOS companion, Smart Stack, watch-face complications and quick completion; same family data.
- Test device pairing, offline/reconnect, privacy and WidgetKit refresh behavior; see [APPLE_INTEGRATION.md](APPLE_INTEGRATION.md).
