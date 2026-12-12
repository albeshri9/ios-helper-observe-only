# مشروع المكتبة المرافقة (Helper.dylib) — العزل الديناميكي بدون جيلبريك

هذا المشروع يبني مكتبة `Helper.dylib` لمعمارية iOS `arm64` متوافقة مع سير عمل **GitHub Actions**، وتنفّذ:
1. إعادة ربط الرموز في `__DATA_CONST,__got` عبر `fishhook` مع تعديل صلاحية الصفحة (`vm_protect`).
2. عزل طلبات النطاق `0devs.org` في `getaddrinfo` بإرجاع فوري (`EAI_NONAME`) لمنع تجميد `Watchdog` (`0x8BADF00D`) في وضع الطيران.
3. اكتشاف عنوان تحميل `ExtensionOVA` ديناميكياً (`_dyld_image_count`) وتسجيل حالة الإزاحات الحرجة (`gate_f0`, `gate_f8`, `off_slot`) عند `T0` وبعد `3.5s`.

## خطوات البناء على ويندوز (GitHub Actions)
1. ارفع جميع ملفات هذا المجلد إلى مستودع GitHub خاص (على الفرع `main`) مع الحفاظ على المسار `.github/workflows/build.yml`.
2. افتح تبويب **Actions** وشغّل **Build iOS Helper.dylib**.
3. بعد اكتمال البناء، حمّل الـ Artifact باسم `Helper-dylib-ios-arm64` واستخرج `Helper.dylib`.

## الحقن والاختبار الميداني (الفجوة الرابعة)
1. احقن `Helper.dylib` في ملف الـ IPA عبر **Sideloadly** (من `Advanced Options -> Inject dylibs/frameworks`) ووقّعه وثبّته على الآيفون.
2. شغّل سجل الجهاز المباشر (3uTools أو `pymobiledevice3 syslog live`) وفلتر بكلمة **`HELPER`**.
3. اختبر التطبيق في **وضع الطيران** لمدة تتجاوز 3 دقائق وتأكد من:
   - ظهور `[HELPER][GOT] rebind_symbols_image(ExtensionOVA) rc=0` دون انهيار.
   - ظهور `[HELPER][NET] Blocked getaddrinfo for ...0devs.org` عند محاولة الاتصال.
   - عدم ظهور أي سجل انهيار `0x8BADF00D` في سجلات `.ips`.
