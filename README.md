# 🌐 NetHealth-Toolkit v2.0
> Profesyonel Ağ İzleme, Güvenlik Denetimi ve Envanter Yönetim Sistemi

NetHealth-Toolkit, yerel ağınızdaki cihazları tespit eden, siber güvenlik zafiyetlerini (açık portları) analiz eden ve tüm bu verileri modern bir web arayüzü ile görselleştiren kapsamlı bir ağ yönetim aracıdır.



## 🚀 Öne Çıkan Özellikler

* **Anlık Ağ Taraması:** Ağdaki cihazların IP, Hostname ve MAC adreslerini saniyeler içinde tespit eder.
* **Gelişmiş Envanter (OUI Lookup):** MAC adreslerinden cihazların markasını (Huawei, Asus, Routerboard vb.) otomatik olarak belirler.
* **Siber Güvenlik Denetimi:** Kritik portları (SMB/445, PostgreSQL/5432, SSH/22 vb.) tarayarak risk analiz raporu oluşturur.
* **Modern Web Dashboard:** Python Flask tabanlı, koyu mod destekli ve özel renk paletli kullanıcı arayüzü.
* **Veri Raporlama:** Tüm ağ envanterini ve tarama sonuçlarını tek tıkla **Excel (CSV)** formatında dışa aktarma.
* **Veritabanı Entegrasyonu:** PostgreSQL kullanarak ağdaki değişiklikleri (Aktif/Pasif cihazlar) tarihsel olarak takip eder.

## 🎨 Tasarım Paleti
Arayüzde kullanılan modern renk şeması:
- **Primary:** `#2bcab5` (Turkuaz - Aktif Cihazlar)
- **Danger:** `#94203b` (Bordo - Kritik Açıklar/Pasif Cihazlar)
- **Warning:** `#b4673e` (Turuncu - Yeni Cihaz Bildirimleri)

## 🛠️ Kullanılan Teknolojiler
* **Scripting:** PowerShell 7
* **Back-end:** Python (Flask), PostgreSQL
* **Front-end:** HTML5, CSS3, JavaScript (Vis.js for Topology)

## 📸 Ekran Görüntüleri

### Ana Yönetim Paneli
![Dashboard Görünümü](web/static/images/dashboard.png)
*Şu anki taramada 58 cihaz tespit edilmiş, 46 cihaz aktif durumdadır.*

### Excel Rapor Çıktısı
![Excel Export](web/static/images/export.png)
*Tüm cihaz verileri marka ve port bilgileriyle raporlanabilir.*

---
© 2026 - **Hüseyin** | İnternet ve Ağ Teknolojileri
