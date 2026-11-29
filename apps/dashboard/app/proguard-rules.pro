# Retrofit y Gson necesitan firmas genéricas, anotaciones y los modelos intactos.
-keepattributes Signature, *Annotation*, EnclosingMethod, InnerClasses
-keep class com.dld.homita.dashboard.data.** { *; }
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken
-dontwarn sun.misc.**

# WorkManager (actualización en segundo plano, UpdateWorker): Room crea WorkDatabase_Impl por reflexión con su
# constructor sin argumentos, y R8 lo eliminaba en la release (la app se cerraba al arrancar, en
# androidx.startup.InitializationProvider). Se conservan los constructores de las bases de datos de Room.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.WorkDatabase_Impl { <init>(); }
