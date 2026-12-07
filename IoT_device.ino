#include <bluefruit.h>

BLEService        parcelService("19b10000-e8f2-537e-4f6c-d104768a1214");
BLECharacteristic buzzerChar("19b10001-e8f2-537e-4f6c-d104768a1214");
BLECharacteristic batteryChar("19b10002-e8f2-537e-4f6c-d104768a1214");

BLEBas            blebas;

const uint8_t SYRENA_BUZZER_PIN = 1;      // D1 - Buzzer
const uint8_t SYRENA_LED_PIN    = 2;      // D2 - Czerwona dioda LED

volatile bool isAlarmActive = false;
uint32_t alarmStartMs       = 0;

unsigned long lastLedToggle = 0;
bool ledState               = false;

unsigned long lastBatReadMs = 0;
uint8_t currentBatteryPct   = 100;

//  FUNKCJA POMIARU BATERII DLA XIAO nRF52840
uint8_t readBatteryPercentage() {
  pinMode(VBAT_ENABLE, OUTPUT);
  digitalWrite(VBAT_ENABLE, LOW);
  delay(2);

  analogReference(AR_INTERNAL_3_0);
  analogReadResolution(12);

  int rawADC = analogRead(PIN_VBAT);
  digitalWrite(VBAT_ENABLE, HIGH);

  float vbat = (rawADC * 3.0f / 4096.0f) * 2.961f;
  uint32_t mvolts = (uint32_t)(vbat * 1000.0f);

  if (mvolts >= 4200) return 100;
  if (mvolts <= 3300) return 0;
  return (uint8_t)((mvolts - 3300) * 100 / (4200 - 3300));
}

void updateBatteryCharacteristics() {
  currentBatteryPct = readBatteryPercentage();
  batteryChar.write8(currentBatteryPct);
  blebas.write(currentBatteryPct);

  if (Bluefruit.connected()) {
    batteryChar.notify8(currentBatteryPct);
    blebas.notify(currentBatteryPct);
  }
}

void stopAlarm() {
  isAlarmActive = false;
  digitalWrite(SYRENA_BUZZER_PIN, LOW);
  digitalWrite(SYRENA_LED_PIN, LOW);
  ledState = false;
}

void connect_callback(uint16_t conn_handle) {
  Serial.println("-> Telefon polaczony. Aktualizuje poziom baterii...");
  updateBatteryCharacteristics();
}

void disconnect_callback(uint16_t conn_handle, uint8_t reason) {
  Serial.println("-> Rozlaczono. Stan alarmu bez zmian.");
}

void buzzerWriteCallback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  if (len > 0) {
    Serial.printf("-> Otrzymano komende: 0x%02X\n", data[0]);

    if (data[0] == 0x01 || data[0] == '1') {
      Serial.println("   [ALARM ON] Start syreny i migania LED");
      isAlarmActive = true;
      alarmStartMs = millis();
    } else if (data[0] == 0x00 || data[0] == '0') {
      Serial.println("   [ALARM OFF] Paczka znaleziona - powrot do ciszy");
      stopAlarm();
    }
  }
}

void setup() {
  Serial.begin(115200);
  while (!Serial && millis() < 5000);

  pinMode(SYRENA_BUZZER_PIN, OUTPUT);
  digitalWrite(SYRENA_BUZZER_PIN, LOW);
  pinMode(SYRENA_LED_PIN, OUTPUT);
  digitalWrite(SYRENA_LED_PIN, LOW);

  Bluefruit.begin();
  Bluefruit.setTxPower(4);
  Bluefruit.setName("SmartP");
  Bluefruit.autoConnLed(false);

  Bluefruit.Periph.setConnectCallback(connect_callback);
  Bluefruit.Periph.setDisconnectCallback(disconnect_callback);

  parcelService.begin();

  buzzerChar.setProperties(CHR_PROPS_READ | CHR_PROPS_WRITE | CHR_PROPS_WRITE_WO_RESP);
  buzzerChar.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  buzzerChar.setWriteCallback(buzzerWriteCallback);
  buzzerChar.begin();
  buzzerChar.write8(0x00);

  batteryChar.setProperties(CHR_PROPS_READ | CHR_PROPS_NOTIFY);
  batteryChar.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  batteryChar.begin();

  blebas.begin();

  updateBatteryCharacteristics();

  Bluefruit.Advertising.addFlags(BLE_GAP_ADV_FLAGS_LE_ONLY_GENERAL_DISC_MODE);
  Bluefruit.Advertising.addName();
  Bluefruit.ScanResponse.addService(parcelService);

  Bluefruit.Advertising.restartOnDisconnect(true);
  Bluefruit.Advertising.setInterval(160, 160);
  Bluefruit.Advertising.start(0);

  uint8_t mac[6];
  Bluefruit.getAddr(mac);
  Serial.printf("\n--- SYSTEM GOTOWY ---\n");
  Serial.printf("MAC: %02X:%02X:%02X:%02X:%02X:%02X | Bateria: %d%%\n",
                mac[5], mac[4], mac[3], mac[2], mac[1], mac[0], currentBatteryPct);
}

void loop() {
  uint32_t now = millis();

  if (!isAlarmActive && (now - lastBatReadMs >= 15000)) {
    lastBatReadMs = now;
    updateBatteryCharacteristics();
  }

  if (isAlarmActive) {

    if (now - lastLedToggle >= 150) {
      lastLedToggle = now;
      ledState = !ledState;
      digitalWrite(SYRENA_LED_PIN, ledState ? HIGH : LOW);
    }

    uint32_t t = now - alarmStartMs;
    uint32_t ph = t % 2400;
    float x = (ph < 1200) ? (float)ph / 1200.0f : 2.0f - (float)ph / 1200.0f;
    x = x * x * (3.0f - 2.0f * x);
    float freq = 900.0f + (1800.0f * x);
    uint32_t halfPeriod = (uint32_t)(1000000.0f / freq / 2.0f);

    for (int i = 0; i < 20; i++) {
      digitalWrite(SYRENA_BUZZER_PIN, HIGH);
      delayMicroseconds(halfPeriod);
      digitalWrite(SYRENA_BUZZER_PIN, LOW);
      delayMicroseconds(halfPeriod);
    }

    delay(2); 
  } else {
    delay(50);
  }
}