# Smart Lokalizator Paczek – System IoT, PUDO & Cloud ERP

## Opis Projektu
System lokalizacji i obsługi przesyłek w punkcie nadawczo-odbiorczym (**PUDO**) oraz magazynie, łączący technologię **Bluetooth Low Energy (BLE)**, przetwarzanie brzegowe na smartfonie (**Edge Computing**), system ERP **Odoo 17** oraz integrację z **InPost ShipX API (Sandbox)**.

System skraca czas wyszukiwania paczek na regałach i automatyzuje obsługę przesyłek **nadawczych (`OUTBOUND`)** oraz **odbiorczych (`INBOUND`)**. Wykorzystuje wielorazowe tagi **Seeed Studio XIAO nRF52840** oraz aplikację mobilną **Flutter (Android)** ze skanerem kodów QR, stabilizowanym radarem RSSI, automatycznym wyzwalaniem LED/buzzera (GATT) i odczytem baterii.

---

## Architektura Systemu
Rozwiązanie łączy pięć warstw spiętych wokół wspólnej bazy danych na **AWS EC2**:

1. **System ERP (Odoo 17):** Moduł `smart_parcel_locator` z podglądem paczek, statusów (`IDLE`, `LOCATING`, `FOUND`, `DELIVERED`), przypisanych adresów MAC i poziomu baterii.
2. **Aplikacja Mobilna (Flutter – Android):** Cztery przepływy PUDO (*Nadanie*, *Wydaj kurierowi*, *Przyjmij od kuriera*, *Wydaj klientowi*), uproszczona lista paczek (numer przesyłki + bateria), skaner QR, radar BLE i klient GATT.
3. **Serwer Centralny (FastAPI):** Asynchroniczne REST API (`Python 3.11`, `SQLAlchemy`, `asyncpg`, `httpx`) w kontenerze Docker na **AWS EC2** (`63.187.131.29`), odpowiadające za normalizację MAC, blokadę kolizji tagów (`409 Conflict`) i logikę PUDO.
4. **InPost ShipX API (Sandbox):** Weryfikacja przesyłek (`_shipment_matches_code` + fallback `/tracking/{code}`), generowanie testowych przesyłek z pollingiem 24-cyfrowego `tracking_number` oraz symulator karty odbioru QR (`client-pass`).
5. **Lokalizatory IoT (Hardware):** Tagi **Seeed Studio XIAO nRF52840** ($3.7\text{ V}$ Li-Ion/LiPo) rozgłaszające reklamy BLE i obsługujące serwer GATT (LED/buzzer + bateria).

---

## Struktura Repozytorium

```text
Smart-lokalizator-paczek/
├── addons/
│   └── smart_parcel_locator/     # Moduł Odoo 17 (WMS / Lokalizator BLE)
├── backend/                      # Serwer REST API (Python / FastAPI)
│   ├── tests/
│   │   ├── test_api.py           # 34 izolowane testy jednostkowe i integracyjne (pytest)
│   │   └── test_live_smoke.py    # Test dymny E2E na żywym FastAPI + PostgreSQL/Odoo
│   ├── Dockerfile
│   ├── pytest.ini
│   ├── requirements.txt
│   └── main.py
├── docs/
│   └── TEST_DOCUMENTATION.md     # Dokumentacja 42 przypadków testowych
├── smart_locator_app/            # Aplikacja mobilna Android (Flutter / Dart)
│   ├── lib/main.dart             # UI PUDO, skaner QR, radar BLE i klient GATT
│   ├── test/widget_test.dart     # 7 testów jednostkowych i widgetów Fluttera
│   └── pubspec.yaml
├── firmware/locator/             # Oprogramowanie Seeed XIAO nRF52840 (BLE + GATT)
├── hardware/                     # Modele obudów 3D i schematy PCB (EasyEDA)
├── ble_lokalizator_spec.md       # Specyfikacja BLE GATT i API dla firmware
├── docker-compose.yml            # Stos Docker (odoo_postgres, odoo_erp, locator_fastapi)
├── INTEGRATION_GUIDE.md          # Przewodnik integracyjny systemu
└── README.md
```

---

## Stos Technologiczny
- **Aplikacja mobilna:** Flutter (Dart), `flutter_blue_plus`, `mobile_scanner`, `http`, `permission_handler`
- **System ERP:** Odoo 17.0 (moduł `smart_parcel_locator`)
- **Backend API:** Python 3.11, FastAPI, SQLAlchemy 2.0 (Async), `asyncpg`, `httpx`
- **Integracja zewnętrzna:** InPost ShipX API v1 (Sandbox)
- **Baza danych:** PostgreSQL 15 (współdzielona baza `odoo_db`)
- **Testy automatyczne:** `pytest`, `pytest-asyncio`, `aiosqlite`, `flutter_test` (42 testy)
- **Infrastruktura:** AWS EC2 (`t3.small`, Ubuntu 22.04 LTS, Elastic IP: `63.187.131.29`), Docker & Docker Compose
- **Hardware:** Seeed Studio XIAO nRF52840 (BLE 5.0)

---

## Architektura i Przepływ Danych

Obróbka sygnału RSSI odbywa się w całości na telefonie (**Edge Computing**). Na serwer w chmurze nie trafiają surowe ramki BLE — przesyłane są wyłącznie zdarzenia biznesowe (`IDLE`, `LOCATING`, `FOUND`, `DELIVERED`) oraz odczyty baterii.

### Stabilizacja pomiaru dBm (Trimmed Mean)
Aby wyeliminować odbicia fal $2.4\text{ GHz}$ od metalowych regałów (wielodrogowość) i fałszywe alarmy:
1. Skaner odbiera świeże ramki w trybie `lowLatency` (`onScanResults`, `continuousUpdates: true`) do bufora z ostatnich **$2\text{ s}$** (maks. $25$ próbek).
2. Osobny timer co **$500\text{ ms}$** przelicza wynik i odświeża widok (2 Hz).
3. Z posortowanych próbek odrzucane jest skrajne **$20\%$** wartości minimalnych i maksymalnych ($k = \lfloor 0{,}2 n \rfloor$ dla $n \ge 5$), a z reszty liczona jest średnia:

$$\overline{\text{RSSI}}_{\text{trimmed}} = \frac{1}{n - 2k} \sum_{i=k+1}^{n-k} \text{RSSI}_{(i)}$$

4. Alarm GATT `0x01` wyzwala się dopiero przy **co najmniej $5$ ramkach** w oknie $2\text{ s}$ i średniej $\ge$ próg (domyślnie $-60\text{ dBm}$). Po każdym połączeniu GATT skanowanie wznawia się automatycznie (wspierane 3-sekundowym watchdogiem).

---

### Cykl życia paczki i tagu BLE

```mermaid
flowchart LR
    A["1. Przyjęcie (QR)<br/>status: IDLE<br/>MAC przypięty"] --> B["2. Start wydawania (QR)<br/>status: LOCATING<br/>Radar BLE co 0,5 s"]
    B --> C["3. Zbliżenie (RSSI >= próg)<br/>GATT 0x01 (Alarm ON)<br/>Odczyt baterii"]
    C --> D["4. Znalezienie na półce<br/>GATT 0x00 (Alarm OFF)<br/>status: FOUND"]
    D --> E["5. Wydanie paczki<br/>status: DELIVERED<br/>MAC zwolniony (NULL)"]
```

---

### Przepływ 1: Przyjęcie paczki do punktu (`OUTBOUND` / `INBOUND`)

Wspólny schemat dla **Nadania od klienta** (`accept-outbound`) oraz **Przyjęcia od kuriera** (`accept-inbound`).

```mermaid
sequenceDiagram
    actor P as Pracownik
    participant App as Aplikacja Flutter
    participant API as FastAPI + Odoo DB
    participant InPost as InPost ShipX

    P->>App: Skanuje QR paczki i QR tagu XIAO (MAC)
    App->>API: POST /api/inpost/accept-outbound (lub accept-inbound)
    API->>InPost: Weryfikacja numeru przesyłki (fallback /tracking)
    InPost-->>API: Dane przesyłki (numer, gabaryt)
    API->>API: Sprawdzenie wolnego MAC (zajęty -> 409) i zapis IDLE
    API-->>App: Paczka dodana do listy i Odoo
```

---

### Przepływ 2: Wyszukiwanie BLE, alarm, bateria i wydanie paczki

Wspólny schemat dla **Wydania kurierowi** (`courier-pickup`) oraz **Wydania klientowi** (`client-verify`, wyłącznie po kodzie QR bez PIN-u).

```mermaid
sequenceDiagram
    actor P as Pracownik
    participant App as Aplikacja Flutter
    participant Tag as Tag XIAO (BLE)
    participant API as FastAPI + Odoo DB

    P->>App: Skanuje QR wydania
    App->>API: POST /api/inpost/client-verify (lub courier-pickup)
    API-->>App: Status LOCATING + adres MAC tagu

    Tag-->>App: Ciągłe ramki BLE (średnia ucinana co 0,5 s)
    Note over App: Średnia z min. 5 ramek >= próg dBm

    App->>Tag: GATT: Zapis 0x01 (LED + Buzzer ON) + odczyt baterii
    Tag-->>App: Poziom baterii (0-100%)
    App->>API: PATCH /api/packages/{mac}/battery

    P->>App: Klika "Wyłącz lokalizator i oznacz jako ZNALEZIONO"
    App->>Tag: GATT: Zapis 0x00 (Alarm OFF) + odczyt baterii
    App->>API: PATCH /api/packages/{mac}/status (FOUND)

    P->>App: Odpina tag i potwierdza wydanie
    App->>API: POST /api/packages/{id}/deliver
    API-->>App: Status DELIVERED + zwolnienie MAC (NULL)
```

---

### Zestawienie kierunków przesyłek

| Etap | Nadanie (`OUTBOUND`) | Odbiór (`INBOUND`) | `status` | Tag BLE (XIAO) |
| :--- | :--- | :--- | :--- | :--- |
| **Przyjęcie** | `accept-outbound` (`dispatched_by_sender`) | `accept-inbound` (`ready_to_pickup`) | `IDLE` | Przypięty (blokada `409`) |
| **Start wydania** | `courier-pickup` | `client-verify` (QR-only) | `LOCATING` | Ciągły skan RSSI (0,5 s) |
| **Alarm + bateria** | `PATCH .../battery` | `PATCH .../battery` | `LOCATING` | GATT `0x01` + odczyt baterii |
| **Znalezienie** | `PATCH .../status` | `PATCH .../status` | `FOUND` | GATT `0x00` + odczyt baterii |
| **Wydanie** | `deliver` (`collected_from_sender`) | `deliver` (`delivered`) | `DELIVERED` | Zwolniony (`NULL`) |

---

## Schemat Bazy Danych (PostgreSQL – `odoo_db`)

Model Odoo `smart.parcel` oraz model SQLAlchemy `Package` współdzielą tabelę **`packages`**. Po wydaniu paczki (`DELIVERED`) kolumna `mac_address` jest zerowana, co umożliwia natychmiastowe ponowne użycie lokalizatora.

```mermaid
erDiagram
    PACKAGES {
        serial id PK "Klucz główny"
        varchar mac_address "MAC tagu XIAO (NULL po wydaniu)"
        varchar package_code UK "Numer przesyłki InPost / kod"
        varchar direction "OUTBOUND | INBOUND"
        varchar parcel_size "Gabaryt: A | B | C"
        integer inpost_shipment_id "ID przesyłki w ShipX"
        varchar inpost_pudo_status "Status PUDO"
        varchar pickup_code "Nieużywane (NULL - QR-only)"
        varchar status "IDLE | LOCATING | FOUND | DELIVERED"
        integer battery_level "Poziom baterii (0-100%)"
        timestamp last_seen "Ostatnia aktualizacja (UTC)"
    }
```

---

## Endpointy REST API (FastAPI – port `8000`)

### Paczki, lokalizacja i bateria

| Metoda | Endpoint | Opis |
| :--- | :--- | :--- |
| `GET` | `/api/packages` | Lista wszystkich paczek (od najnowszych). |
| `POST` | `/api/packages/register` | Rejestracja techniczna paczki (`package_code`, `mac_address`). |
| `POST` | `/api/locate/{mac_address}` | Ustawia status `LOCATING` (akceptuje MAC z dwukropkami i bez). |
| `PATCH` | `/api/packages/{mac_address}/battery` | Zapisuje `battery_level` (`0–100%`, poza zakresem `400`). |
| `PATCH` | `/api/packages/{mac_address}/status` | Aktualizuje status (np. `FOUND`) i opcjonalnie baterię. |
| `POST` | `/api/packages/{id}/deliver` | Oznacza `DELIVERED`, aktualizuje status PUDO i zwalnia MAC. |

### Integracja PUDO z InPost ShipX Sandbox

| Metoda | Endpoint | Opis |
| :--- | :--- | :--- |
| `POST` | `/api/inpost/create-outbound-shipment` | Tworzy testowe nadanie w Sandbox i zwraca `tracking_number` + QR. |
| `POST` | `/api/inpost/accept-outbound` | Przyjmuje nadanie od klienta, weryfikuje w ShipX i przypina MAC. |
| `POST` | `/api/inpost/courier-pickup` | Weryfikuje QR kuriera (`OUTBOUND`) i uruchamia `LOCATING`. |
| `POST` | `/api/inpost/simulate-ready-for-pickup` | Tworzy testową paczkę `INBOUND` w ShipX i zapisuje ją z tagiem. |
| `POST` | `/api/inpost/accept-inbound` | Przyjmuje paczkę od kuriera (`ready_to_pickup`) i przypina MAC. |
| `POST` | `/api/inpost/client-verify` | Weryfikuje QR klienta (`INBOUND`, bez PIN-u) i uruchamia `LOCATING`. |
| `GET` | `/api/inpost/client-pass/{code}` | Strona HTML z QR oryginalnego numeru przesyłki (symulator InPost Mobile). |

---

## Specyfikacja BLE GATT (Seeed XIAO nRF52840)

* **Serwis lokalizatora:** `19b10000-e8f2-537e-4f6c-d104768a1214`
  * **LED / Buzzer (`Write`):** `19b10001-e8f2-537e-4f6c-d104768a1214` (`0x01` = ON, `0x00` = OFF)
  * **Bateria własna (`Read`, 1 bajt `0–100`):** `19b10002-e8f2-537e-4f6c-d104768a1214`
* **Standardowy BLE Battery Service (`Read`, 1 bajt `0–100`):** serwis `180F`, charakterystyka `2A19`

Pełny kontrakt dla firmware znajduje się w pliku [`ble_lokalizator_spec.md`](./ble_lokalizator_spec.md).

---

## Testy Automatyczne (42/42 zaliczone)

| Warstwa | Plik | Liczba testów | Zakres |
| :--- | :--- | :---: | :--- |
| **Backend (izolowany)** | `backend/tests/test_api.py` | 34 | Normalizacja MAC, parsowanie QR, regresja nadpisywania paczek, błędy ShipX, pełne cykle `OUTBOUND`/`INBOUND`, konflikty MAC (`409`), bateria `0–100%`. |
| **Integracja live** | `backend/tests/test_live_smoke.py` | 1 | Pełny cykl `IDLE → LOCATING → bateria → FOUND → DELIVERED` na żywym FastAPI + PostgreSQL/Odoo. |
| **Aplikacja mobilna** | `smart_locator_app/test/widget_test.dart` | 7 | Normalizacja MAC (w tym JSON z QR) oraz testy UI PUDO i walidacji formularzy. |

Szczegółowy opis przypadków testowych znajduje się w [`docs/TEST_DOCUMENTATION.md`](./docs/TEST_DOCUMENTATION.md).

```bash
# Backend (AWS EC2 / Docker)
docker exec locator_fastapi pytest -v tests/test_api.py
docker exec locator_fastapi pytest -v -m live tests/test_live_smoke.py
```

```cmd
# Aplikacja mobilna (lokalnie, bez podłączonego telefonu)
cd smart_locator_app
flutter test --reporter expanded
```

---

## Instrukcja Wdrożenia i Uruchomienia

### 1. Serwer Chmurowy (AWS EC2 – Docker Compose)
```bash
cd ~/Smart-lokalizator-paczek
git checkout rbronka
git pull origin rbronka

# Wymaga zmiennych INPOST_ORG_ID oraz INPOST_TOKEN w środowisku
docker compose up -d --build

# Pierwsza instalacja modułu 'smart_parcel_locator' w bazie odoo_db
docker exec -it odoo_erp odoo --db_host=db-odoo -r odoo -w odoopassword -d odoo_db -i smart_parcel_locator --stop-after-init --no-http
docker restart odoo_erp
```
- **Panel ERP Odoo 17:** `http://63.187.131.29:8069` (login: `admin`, hasło: `admin`)
- **Swagger FastAPI:** `http://63.187.131.29:8000/docs`

### 2. Aplikacja Mobilna (Flutter – Android)
```cmd
cd smart_locator_app
flutter pub get
flutter test --reporter expanded
flutter run --release
```
