# kotlinx.serialization ships its own R8 rules; keep our @Serializable models' generated serializers explicit as well,
# because the library store and server responses are decoded through them.
-keepclassmembers @kotlinx.serialization.Serializable class app.fword.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class app.fword.**$$serializer { *; }
-keepattributes *Annotation*, InnerClasses
