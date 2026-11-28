# Dashboard Remote Access

## Dashboard je nyní přístupný odkudkoliv! 🌐

### Změna:
- **Před**: `--host 127.0.0.1` (jen lokálně na RPi)
- **Po**: `--host 0.0.0.0` (všechny síťové rozhraní)

### Přístup k dashboardu:

#### 1️⃣ Z AP WiFi (auto připojené)
```
http://192.168.4.1:8900
```

#### 2️⃣ Z domácí sítě (ethernet uplink)
```
http://192.168.82.107:8900
       ↑ IP adresa RPi v domácí síti
```

#### 3️⃣ Z internetu (s port forwardingem na routeru)
```
http://your-public-ip:8900
```

### Bezpečnostní poznámka:

Dashboard **nemá autentizaci**! 

**Doporučení:**
- Používej jen v důvěryhodné síti
- Nebo přidej firewall pravidla:
  ```bash
  # Povolit jen z domácí sítě
  sudo iptables -A INPUT -p tcp --dport 8900 -s 192.168.82.0/24 -j ACCEPT
  sudo iptables -A INPUT -p tcp --dport 8900 -j DROP
  ```

### Testování:

```bash
# Na RPi
curl http://0.0.0.0:8900

# Z jiného PC v síti
curl http://192.168.82.107:8900
```

### Use Case: Observe monitoring z pohodlí domova

```
[Auto na příjezdové cestě]
        ↓ WiFi (FSD-PC)
   [RPi v garáži] ← observe mode
        ↓ ethernet
   [Domácí síť]
        ↓
  [Ty u počítače] ← http://192.168.82.107:8900
```

Můžeš sedět doma a sledovat live co auto posílá Tesle! 📊
