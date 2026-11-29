# Smart Lokalizator Paczek – System IoT, PUDO & Cloud ERP

## Opis Projektu
System lokalizacji i obsługi przesyłek w punkcie nadawczo-odbiorczym (**PUDO**) oraz magazynie, łączący technologię **Bluetooth Low Energy (BLE)**, przetwarzanie brzegowe na smartfonie (**Edge Computing**), chmurowy system klasy ERP (**Odoo 17**) oraz integrację z **InPost ShipX API (Sandbox)**.

Celem projektu jest skrócenie czasu poszukiwania przesyłek na regałach oraz automatyzacja obiegu paczek **nadawczych (`OUTBOUND`)** i **odbiorczych (`INBOUND`)**. System wykorzystuje wielorazowe lokalizatory oparte na mikrokontrolerze **Seeed Studio XIAO nRF52840** oraz aplikację mobilną **Flutter (Android)** z wbudowanym skanerem kodów QR, stabilizowanym radarem RSSI, automatycznym wyzwalaniem sygnalizacji świetlno-dźwiękowej (GATT) i telemetrią poziomu baterii.

---

## Architektura Systemu
Rozwiązanie łączy pięć warstw zintegrowanych wokół wspólnej bazy danych w chmurze **AWS EC2**:

1. **System ERP (Web Frontend & WMS):** Dedykowany moduł `smart_parcel_locator` w **Odoo 17**, zapewniający podgląd przesyłek w czasie rzeczywistym (`IDLE`, `LOCATING`, `FOUND`, `DELIVERED`), kierunku (`OUTBOUND`/`INBOUND`), statusów PUDO, przypisanych adresów MAC oraz poziomu baterii.
2. **Aplikacja Mobilna (Edge Computing, QR & BLE Radar):** Uproszczona aplikacja **Flutter** (Android) z czterema przepływami PUDO (*Nadanie*, *Wydaj kurierowi*, *Przyjmij od kuriera*, *Wydaj klientowi*). Lista paczek prezentuje kluczowe informacje (numer przesyłki i stan baterii). Aplikacja realizuje ciągły pomiar RSSI z filtracją wielodrogowości, automatyczne włączanie alarmu (`0x01`), ręczne wyłączanie (`0x00` → `FOUND`) oraz odczyt baterii przez GATT.
3. **Serwer Centralny (Cloud Backend API):** Asynchroniczny serwer **Python (FastAPI + SQLAlchemy/asyncpg + httpx)** w kontenerze Docker na **AWS EC2** (`63.187.131.29`), obsługujący aplikację mobilną, normalizację adresów MAC, blokadę kolizji tagów (`409 Conflict`) i komunikację z InPost ShipX.
4. **Integracja Kurierska (InPost ShipX Sandbox API):** Weryfikacja istnienia przesyłek (`_shipment_matches_code` + fallback `/tracking/{code}`), generowanie testowych przesyłek `OUTBOUND` i `INBOUND` z asynchronicznym pollingiem 24-cyfrowego `tracking_number` oraz symulator karty odbioru QR HTML (`client-pass`).
5. **Lokalizatory IoT (Hardware):** Tagi oparte na **Seeed Studio XIAO nRF52840**, zasilane akumulatorem Li-Ion/LiPo ($3.7\text{ V}$), rozgłaszające ramki BLE Advertising i udostępniające serwer GATT do sterowania LED/buzzerem oraz raportowania poziomu baterii.

---

## Struktura Repozytorium

```text
Smart-lokalizator-paczek/
├── addons/
│   └── smart_parcel_locator/     # Niestandardowy moduł Odoo 17 (WMS / Lokalizator BLE)
│       ├── security/             # Uprawnienia dostępu (ir.model.access.csv)
│       ├── __init__.py           # Inicjalizacja pakietu Python
│       ├── __manifest__.py       # Definicja i konfiguracja modułu Odoo
│       ├── models.py             # Model ORM (smart.parcel) zmapowany na tabelę 'packages'
│       └── views.xml             # Widoki tabeli (Tree), formularzy (Form) i odznak statusów
├── backend/                      # Serwer REST API (Python / FastAPI)
│   ├── tests/
│   │   ├── test_api.py           # 34 izolowane testy jednostkowe i integracyjne (pytest + SQLite)
│   │   └── test_live_smoke.py    # Test dymny E2E na żywym FastAPI + PostgreSQL/Odoo
│   ├── Dockerfile                # Obraz kontenera backendu
│   ├── pytest.ini                # Konfiguracja pytest-asyncio
│   ├── requirements.txt          # Zależności (FastAPI, Uvicorn, SQLAlchemy, asyncpg, httpx)
│   └── main.py                   # Logika API, integracja z InPost ShipX i bazą PostgreSQL
├── docs/
│   └── TEST_DOCUMENTATION.md     # Dokumentacja wszystkich 42 przypadków testowych
├── smart_locator_app/            # Aplikacja mobilna Android (Flutter / Dart)
│   ├── android/                  # Konfiguracja natywna Android (uprawnienia BLE, kamera, HTTP)
│   ├── lib/
│   │   └── main.dart             # UI PUDO, skaner QR, klient REST, radar BLE i filtr RSSI
│   ├── test/
│   │   └── widget_test.dart      # 7 testów jednostkowych i widgetów Fluttera
│   └── pubspec.yaml              # Zależności (flutter_blue_plus, mobile_scanner, http, permission_handler)
├── firmware/                     # Oprogramowanie wbudowane dla Seeed XIAO nRF52840
│   └── locator/                  # BLE Advertising + Serwer GATT (LED/Buzzer + Bateria)
├── hardware/                     # Projekty sprzętowe
│   ├── 3d_models/                # Modele obudów (STL / OpenSCAD)
│   └── schematics/               # Schematy elektroniczne i projekty PCB (EasyEDA)
├── ble_lokalizator_spec.md       # Specyfikacja kontraktu BLE GATT i API dla firmware
├── docker-compose.yml            # Stos Docker (odoo_postgres, odoo_erp, locator_fastapi)
├── INTEGRATION_GUIDE.md          # Przewodnik integracyjny systemu
└── README.md                     # Główna dokumentacja projektu
```

---

## Stos Technologiczny
- **Aplikacja mobilna:** Flutter (Dart), `flutter_blue_plus` (BLE Low Latency Scanner & GATT Client), `mobile_scanner` (QR), `http`, `permission_handler`
- **System ERP:** Odoo 17.0 (moduł `smart_parcel_locator` zintegrowany na poziomie ORM)
- **Backend API:** Python 3.11, FastAPI, SQLAlchemy 2.0 (Async), `asyncpg`, `httpx`
- **Integracja zewnętrzna:** InPost ShipX API v1 (Sandbox)
- **Baza danych:** PostgreSQL 15 (współdzielona baza `odoo_db` dla Odoo i FastAPI)
- **Testy automatyczne:** `pytest`, `pytest-asyncio`, `aiosqlite`, `flutter_test` (łącznie 42 testy)
- **Infrastruktura i DevOps:** AWS EC2 (`t3.small`, Ubuntu 22.04 LTS, Elastic IP: `63.187.131.29`), Docker & Docker Compose
- **Urządzenia IoT:** Seeed Studio XIAO nRF52840 (Bluetooth Low Energy 5.0)

---

## Architektura i Przepływ Danych

System opiera się na paradygmacie **Edge Computing**: surowe pakiety BLE i pomiary RSSI są przetwarzane w całości lokalnie na smartfonie pracownika i nie obciążają backendu. Do serwera w chmurze AWS trafiają wyłącznie zdarzenia biznesowe (`accept-outbound`, `accept-inbound`, `courier-pickup`, `client-verify`, `LOCATING`, `FOUND`, `DELIVERED`) oraz odczyty poziomu baterii.

### Stabilizacja pomiaru dBm i filtracja wielodrogowości
W warunkach magazynowych fale radiowe $2.4\text{ GHz}$ podlegają odbiciom od metalowych regałów (zjawisko wielodrogowości – *multipath propagation*), co wywołuje gwałtowne skoki i zaniki RSSI. Aby połączyć płynność odczytu z odpornością na fałszywe alarmy, zastosowano wielostopniowy potok przetwarzania:

1. **Ciągła akwizycja świeżych ramek:** Skaner korzysta ze strumienia `FlutterBluePlus.onScanResults` w trybie `AndroidScanMode.lowLatency` z `continuousUpdates: true` i `continuousDivisor: 1`. Odrzucane są nieprawidłowe wartości spoza zakresu fizycznego (`127`, $> 0\text{ dBm}$, $< -120\text{ dBm}$).
2. **Bufor czasowy i rozdzielenie od UI:** Próbki wpadają w tle do bufora z ostatnich **$2\text{ s}$** (maksymalnie $25$ ramek). Osobny timer (`Timer.periodic`) co **$500\text{ ms}$** usuwa przeterminowane wpisy, przelicza wynik i odświeża ekran (2 Hz).
3. **Średnia ucinana (Trimmed Mean – 20%):** Posortowane rosnąco próbki w oknie $2\text{ s}$ są przycinane z obu końców o $k = \lfloor 0{,}2 n \rfloor$ wartości skrajnych (dla $n \ge 5$, dla $n \in \{3, 4\}$ odrzucana jest jedna wartość min. i maks.):

$$\overline{\text{RSSI}}_{\text{trimmed}} = \frac{1}{n - 2k} \sum_{i=k+1}^{n-k} \text{RSSI}_{(i)}$$

4. **Wieloramkowy warunek wyzwolenia:** Komenda GATT `0x01` zostaje wysłana dopiero wtedy, gdy w bieżącym oknie $2\text{ s}$ zebrano **co najmniej 5 ramek**, a średnia ucinana osiągnie próg (domyślnie $-60\text{ dBm}$).
5. **Odporność na sesje GATT:** Przed połączeniem GATT skanowanie jest zatrzymywane, a w bloku `finally` po rozłączeniu bufor jest czyszczony i skaner uruchamia się ponownie. Niezależnie działa **3-sekundowy watchdog** wznawiający skan, gdyby Android przerwał go w tle.

---

### Przepływ 1: Przyjęcie przesyłki do punktu PUDO (`OUTBOUND` i `INBOUND`)

Obsługa przyjęcia paczki od klienta (nadanie) lub od kuriera (do odbioru), weryfikacja w **InPost ShipX Sandbox**, normalizacja adresu MAC i blokada duplikatów tagów BLE.

```mermaid
sequenceDiagram
    actor P as Pracownik PUDO
    participant App as Aplikacja Flutter (QR)
    participant API as FastAPI (AWS EC2 :8000)
    participant InPost as InPost ShipX Sandbox
    participant DB as PostgreSQL / Odoo 17

    P->>App: Wybiera "Nadanie (od klienta)" lub "Przyjmij od kuriera"
    P->>App: Skanuje QR etykiety paczki oraz QR tagu XIAO (MAC)
    Note over App: Normalizacja MAC (np. aabbccddeeff -> AA:BB:CC:DD:EE:FF)

    alt Nadanie (OUTBOUND)
        App->>API: POST /api/inpost/accept-outbound {code, mac_address}
    else Przyjęcie od kuriera (INBOUND)
        App->>API: POST /api/inpost/accept-inbound {code, mac_address}
    end

    API->>InPost: Weryfikacja przesyłki (organizations/shipments + _shipment_matches_code)
    opt Brak na liście organizacji (paczka wyklikana w panelu WWW)
        API->>InPost: Fallback GET /v1/tracking/{code}
    end
    InPost-->>API: Metadane przesyłki (tracking_number, id, gabaryt)

    API->>DB: Sprawdzenie czy MAC jest wolny (zajęty -> 409 Conflict)
    API->>DB: Zapis rekordu (status: IDLE, direction: OUTBOUND/INBOUND, mac_address)
    API-->>App: Potwierdzenie (dispatched_by_sender / ready_to_pickup)
    Note over DB: Paczka natychmiast widoczna w Odoo 17 oraz na liście w aplikacji
```

---

### Przepływ 2: Weryfikacja wydania (QR), Radar BLE, Alarm GATT (`0x01`/`0x00`), Bateria i Zwolnienie Tagu

Wspólna ścieżka odnalezienia i wydania paczki — dla kuriera (`OUTBOUND`) oraz dla klienta (`INBOUND`, weryfikacja wyłącznie po kodzie QR bez PIN-u).

```mermaid
sequenceDiagram
    actor P as Pracownik PUDO
    participant App as Aplikacja Flutter (QR + Radar BLE)
    participant Tag as Lokalizator XIAO nRF52840
    participant API as FastAPI (AWS EC2 :8000)
    participant DB as PostgreSQL / Odoo 17

    P->>App: Skanuje QR ("Wydaj kurierowi" lub "Wydaj klientowi")
    Note over App: Akceptuje oryginalną etykietę, URL, JSON lub kartę HTML client-pass

    alt Wydanie kurierowi (OUTBOUND)
        App->>API: POST /api/inpost/courier-pickup {code}
    else Wydanie klientowi (INBOUND, bez PIN-u)
        App->>API: POST /api/inpost/client-verify {code}
    end

    API->>DB: Weryfikacja kierunku i statusu (!= DELIVERED) -> status = LOCATING
    API-->>App: Dane paczki + docelowy adres MAC tagu BLE

    loop Ciągłe skanowanie BLE (onScanResults, bufor 2 s, odświeżanie co 0,5 s)
        Tag-->>App: [BLE Advertising] Ramki reklamowe (surowy RSSI w dBm)
        Note over App: Średnia ucinana 20% + aktualizacja UI i paska sygnału
    end

    Note over App,Tag: Warunek: min. 5 ramek w oknie 2 s oraz średnia >= próg dBm
    App->>App: Zatrzymuje skanowanie BLE
    App->>Tag: [BLE GATT] Connect -> Zapis 0x01 (LED + Buzzer ON)
    App->>Tag: [BLE GATT] Odczyt baterii (180F/2A19 lub 19b10002)
    Tag-->>App: Poziom baterii (0-100%)
    App->>Tag: [BLE GATT] Disconnect -> czyszczenie bufora i wznowienie skanu
    App->>API: PATCH /api/packages/{mac}/battery {battery_level}
    API->>DB: Aktualizacja battery_level i last_seen

    P->>App: Odnajduje paczkę i klika "Wyłącz lokalizator i oznacz jako ZNALEZIONO"
    App->>Tag: [BLE GATT] Connect -> Zapis 0x00 (Alarm OFF) + odczyt baterii -> Disconnect
    App->>API: PATCH /api/packages/{mac}/status {status: "FOUND", battery_level}
    API->>DB: Aktualizacja status = FOUND i poziomu baterii

    P->>App: Odpina tag i klika "Potwierdź wydanie"
    opt Alarm nadal aktywny
        App->>Tag: [BLE GATT] Automatyczny zapis 0x00 (wyłączenie alarmu)
    end
    App->>API: POST /api/packages/{id}/deliver
    API->>DB: status = DELIVERED, pudo_status = delivered/collected_from_sender, mac_address = NULL
    API-->>App: Potwierdzenie wydania (tag BLE zwolniony do ponownego użycia)
```

---

### Zestawienie stanów i przejść w obu kierunkach

| Etap | Nadanie (`OUTBOUND`) | Odbiór (`INBOUND`) | Pole `status` | Stan tagu BLE (XIAO) |
| :--- | :--- | :--- | :--- | :--- |
| **1. Przyjęcie do punktu** | `POST /api/inpost/accept-outbound` (`dispatched_by_sender`) | `POST /api/inpost/accept-inbound` (`ready_to_pickup`) | `IDLE` | Przypięty MAC (unikalny, blokada `409`) |
| **2. Start wydawania (QR)** | `POST /api/inpost/courier-pickup` | `POST /api/inpost/client-verify` (QR-only) | `LOCATING` | Ciągłe skanowanie RSSI (odświeżanie 0,5 s) |
| **3. Zbliżenie (RSSI ≥ próg)** | `PATCH /api/packages/{mac}/battery` | `PATCH /api/packages/{mac}/battery` | `LOCATING` | GATT `0x01` (LED + buzzer ON) + odczyt baterii |
| **4. Znalezienie na półce** | `PATCH /api/packages/{mac}/status` | `PATCH /api/packages/{mac}/status` | `FOUND` | GATT `0x00` (LED + buzzer OFF) + odczyt baterii |
| **5. Wydanie z punktu** | `POST /api/packages/{id}/deliver` (`collected_from_sender`) | `POST /api/packages/{id}/deliver` (`delivered`) | `DELIVERED` | Zwolniony (`mac_address = NULL`) |

---

## Schemat Bazy Danych (PostgreSQL – `odoo_db`)

Model Odoo `smart.parcel` oraz model SQLAlchemy `Package` współdzielą pojedynczą tabelę **`packages`** w bazie `odoo_db`. Po wydaniu przesyłki (`DELIVERED`) pole `mac_address` jest zerowane, co pozwala natychmiast przypisać ten sam fizyczny lokalizator do kolejnej paczki.

```mermaid
erDiagram
    PACKAGES {
        serial id PK "Klucz główny"
        varchar mac_address "Adres MAC tagu XIAO (AA:BB:CC:DD:EE:FF, NULL po wydaniu)"
        varchar package_code UK "24-cyfrowy numer przesyłki InPost lub kod testowy"
        varchar direction "Kierunek: OUTBOUND | INBOUND"
        varchar parcel_size "Gabaryt przesyłki: A | B | C"
        integer inpost_shipment_id "Numeryczne ID przesyłki w InPost ShipX"
        varchar inpost_pudo_status "dispatched_by_sender | ready_to_pickup | collected_from_sender | delivered"
        varchar pickup_code "Nieużywane (NULL - weryfikacja wyłącznie po QR)"
        varchar status "Status operacyjny: IDLE | LOCATING | FOUND | DELIVERED"
        integer battery_level "Poziom naładowania baterii tagu (0-100%)"
        timestamp last_seen "Czas ostatniej aktualizacji (UTC)"
        integer create_uid "Kolumna systemowa ORM Odoo"
        timestamp create_date "Kolumna systemowa ORM Odoo"
        integer write_uid "Kolumna systemowa ORM Odoo"
        timestamp write_date "Kolumna systemowa ORM Odoo"
    }
```

---

## Endpointy REST API (FastAPI – port `8000`)

### Zarządzanie paczkami, lokalizacją i telemetrią BLE

| Metoda | Endpoint | Opis działania |
| :--- | :--- | :--- |
| `GET` | `/api/packages` | Zwraca listę wszystkich paczek (posortowaną od najnowszych). |
| `POST` | `/api/packages/register` | Rejestruje paczkę techniczną (`package_code`, `mac_address`) ze statusem `IDLE`. |
| `POST` | `/api/locate/{mac_address}` | Przełącza paczkę w stan `LOCATING` (akceptuje MAC z dwukropkami i bez). |
| `PATCH` | `/api/packages/{mac_address}/battery` | Zapisuje poziom baterii `battery_level` (`0–100%`, poza zakresem `400`, brak MAC `404`). |
| `PATCH` | `/api/packages/{mac_address}/status` | Aktualizuje status (np. `FOUND`) wraz z opcjonalnym `battery_level`. |
| `POST` | `/api/packages/{id}/deliver` | Oznacza paczkę jako `DELIVERED`, aktualizuje status PUDO i zwalnia `mac_address`. |

### Integracja PUDO z InPost ShipX Sandbox

| Metoda | Endpoint | Opis działania |
| :--- | :--- | :--- |
| `POST` | `/api/inpost/create-outbound-shipment` | Tworzy testową przesyłkę nadawczą w InPost Sandbox i zwraca `tracking_number` + `qr_image_url`. |
| `POST` | `/api/inpost/accept-outbound` | Przyjmuje nadanie od klienta, weryfikuje w ShipX i przypina wolny MAC (`409` przy konflikcie). |
| `POST` | `/api/inpost/courier-pickup` | Weryfikuje QR kuriera dla paczki `OUTBOUND` i uruchamia stan `LOCATING`. |
| `POST` | `/api/inpost/simulate-ready-for-pickup` | Tworzy testową paczkę `INBOUND` w ShipX (z pollingiem numeru) i zapisuje ją z tagiem w bazie. |
| `POST` | `/api/inpost/accept-inbound` | Przyjmuje paczkę od kuriera do odbioru (`ready_to_pickup`) i przypina tag BLE. |
| `POST` | `/api/inpost/client-verify` | Weryfikuje QR klienta (bez PIN-u) dla paczki `INBOUND` i uruchamia `LOCATING`. |
| `GET` | `/api/inpost/client-pass/{code}` | Renderuje widok HTML z kodem QR oryginalnego numeru przesyłki (symulator InPost Mobile w Sandbox). |

---

## Specyfikacja BLE GATT (Integracja z Seeed XIAO nRF52840)

Płytka XIAO rozgłasza pakiety **BLE Advertising** (tryb *Connectable*, stały adres MAC) i wystawia poniższe charakterystyki GATT:

* **Serwis lokalizatora:** `19b10000-e8f2-537e-4f6c-d104768a1214`
  * **Sterowanie LED / Buzzerem (`Write`):** `19b10001-e8f2-537e-4f6c-d104768a1214`
    * `0x01` → włączenie sygnalizacji świetlnej i dźwiękowej
    * `0x00` → wyłączenie sygnalizacji
  * **Bateria — wariant własny (`Read`, 1 bajt `0–100`):** `19b10002-e8f2-537e-4f6c-d104768a1214`
* **Bateria — standardowy BLE Battery Service (`Read`, 1 bajt `0–100`):**
  * **Service UUID:** `0000180f-0000-1000-8000-00805f9b34fb` (`180F`)
  * **Characteristic UUID:** `00002a19-0000-1000-8000-00805f9b34fb` (`2A19`)

Aplikacja automatycznie obsługuje oba warianty odczytu baterii (podczas włączania alarmu `0x01` oraz podczas oznaczania `FOUND` komendą `0x00`). Pełny kontrakt dla programisty firmware znajduje się w pliku [`ble_lokalizator_spec.md`](./ble_lokalizator_spec.md).

---

## Testy Automatyczne (42/42 zaliczone)

System posiada trzywarstwowy zestaw testów automatycznych opisany szczegółowo w [`docs/TEST_DOCUMENTATION.md`](./docs/TEST_DOCUMENTATION.md):

| Warstwa | Plik | Liczba testów | Zakres weryfikacji |
| :--- | :--- | :---: | :--- |
| **Backend (izolowany)** | `backend/tests/test_api.py` | 34 | Normalizacja MAC, parsowanie QR/URL/JSON, regresja nadpisywania paczek przy błędzie filtra ShipX, błędy `401/403 → 502`, pełne cykle `OUTBOUND`/`INBOUND`, konflikty MAC (`409`) i zwalnianie tagów, walidacja brzegowa baterii (`-1..101`). |
| **Integracja live** | `backend/tests/test_live_smoke.py` | 1 | Pełny cykl `IDLE → LOCATING → bateria → FOUND → DELIVERED` na żywych kontenerach FastAPI + PostgreSQL/Odoo. |
| **Aplikacja mobilna** | `smart_locator_app/test/widget_test.dart` | 7 | Normalizacja MAC (w tym JSON z QR) oraz testy widgetów `HomeScreen` (4 przyciski PUDO, podwójne skanery QR, walidacja formularzy). |

### Uruchamianie testów

**Backend (AWS EC2 / Docker):**
```bash
docker exec locator_fastapi pytest -v tests/test_api.py
docker exec locator_fastapi pytest -v -m live tests/test_live_smoke.py
```

**Aplikacja mobilna (lokalnie, bez podłączonego telefonu):**
```cmd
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

# Uruchomienie bazy PostgreSQL, systemu Odoo 17 oraz serwera FastAPI
# (wymaga zmiennych środowiskowych INPOST_ORG_ID oraz INPOST_TOKEN dla ShipX Sandbox)
docker compose up -d --build

# Pierwsza instalacja modułu 'smart_parcel_locator' w bazie odoo_db
docker exec -it odoo_erp odoo --db_host=db-odoo -r odoo -w odoopassword -d odoo_db -i smart_parcel_locator --stop-after-init --no-http
docker restart odoo_erp
```
- **Panel ERP Odoo 17:** `http://63.187.131.29:8069` (login: `admin`, hasło: `admin`)
- **Dokumentacja Swagger FastAPI:** `http://63.187.131.29:8000/docs`

### 2. Aplikacja Mobilna (Flutter – Android)
```cmd
cd smart_locator_app
flutter pub get
flutter test --reporter expanded
flutter run --release
```
