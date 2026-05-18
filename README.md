# discourse-group-chiefs

Wiederkehrende Audit-Reports an Gruppen-Chiefs per DM. Jede Gruppe bekommt einen
**Chief** (muss Group Owner sein), der in einstellbarer Frequenz (woechentlich /
zweiwoechentlich / monatlich) einen automatischen Report bekommt: Mitglieder-Delta,
Top-Beitraeger, inaktive Mitglieder, heisseste Topics.

## Features (Phase 1)

- Pro Gruppe: Chief auswaehlen, Audit aktivieren, Frequenz setzen
- Scheduled Job laeuft stuendlich, sendet DM wenn faellig
- Metriken: Mitglieder (Delta), Aktivitaet (Posts/Topics/Likes), Top-Beitraeger,
  inaktive Mitglieder (Threshold konfigurierbar), heisseste Topics
- Audit-Historie in eigener Tabelle (`group_chief_audits`) mit JSONB-Metriken
- Test-Endpoint "Audit jetzt senden" fuer manuelle Trigger
- Min-Members-Threshold (default: 3), darunter wird kein Audit erstellt

## Installation

In `app.yml` (Discourse Standard-Install via discourse_docker):

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/oxscience/discourse-group-chiefs.git
```

Dann `./launcher rebuild app`.

## Konfiguration

Admin > Settings > Plugins:

- `group_chiefs_enabled` — Feature global an/aus (default: true)
- `group_chiefs_min_members` — ab N Mitgliedern wird Audit erstellt (default: 3)
- `group_chiefs_chief_must_be_owner` — Chief muss Group Owner sein (default: true)
- `group_chiefs_inactive_days_threshold` — Tage ohne Login = inaktiv (default: 30)
- `group_chiefs_top_contributors_count` — Anzahl Top-Beitraeger im Report (default: 5)
- `group_chiefs_top_topics_count` — Anzahl Topics im Report (default: 3)
- `group_chiefs_pm_title_prefix` — Praefix fuer DM-Titel (default: "Wochen-Audit")

Pro Gruppe (in Group-Edit-View):

- Toggle "Audit aktivieren"
- User-Picker "Chief" (zeigt nur Group Owners)
- Dropdown "Frequenz" (Weekly / Biweekly / Monthly)
- Button "Audit jetzt senden" (fuer Test)

## Datenmodell

### Tabelle `group_chief_audits`

| Spalte         | Typ       | Bemerkung                              |
| -------------- | --------- | -------------------------------------- |
| id             | integer   | PK                                     |
| group_id       | integer   | FK Groups                              |
| chief_id       | integer   | FK Users                               |
| sent_at        | datetime  | Wann gesendet                          |
| post_id        | integer   | DM-Post-ID (optional)                  |
| topic_id       | integer   | DM-Topic-ID (optional)                 |
| metrics        | jsonb     | Snapshot aller Metriken                |
| status         | string    | `sent` / `failed`                      |
| error_message  | text      | bei failed                             |
| created_at     | datetime  |                                        |
| updated_at     | datetime  |                                        |

### Group Custom Fields

- `chief_user_id` (string, User-ID)
- `audit_enabled` (boolean)
- `audit_frequency` (string: `weekly` / `biweekly` / `monthly`)
- `last_audit_sent_at` (string, ISO8601)
- `audit_template` (string, fuer spaeter)

## API-Endpoints

| Method | Pfad                                    | Was                          |
| ------ | --------------------------------------- | ---------------------------- |
| GET    | `/group-chiefs/:group_id/settings`      | Aktuelle Einstellungen lesen |
| PUT    | `/group-chiefs/:group_id/settings`      | Chief/Toggle/Frequency setzen|
| POST   | `/group-chiefs/:group_id/send_now`      | Manuell Audit senden         |
| GET    | `/group-chiefs/:group_id/history`       | Letzte 20 Audits             |

Berechtigung: Admin oder Group Owner.

## Roadmap

- **Phase 2:** KI-Zusammenfassung der Metriken via Claude (Privacy-konform)
  Smartere Inaktiv-Erkennung (vorher aktiv -> jetzt still)
  Heatmap nach Wochentag/Uhrzeit
- **Phase 3:** Bidirektionale Interaktion (Chief antwortet im DM mit Kommandos)
  Trend-Vergleich zur Vorwoche
  Slack/Email-Mirror

## Lizenz

MIT
