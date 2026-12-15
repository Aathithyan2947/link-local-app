# Razorpay checkout (razorpay_flutter): keep the SDK and its payment callbacks through R8.
-keepattributes *Annotation*
-dontwarn com.razorpay.**
-keep class com.razorpay.** {*;}
-keepclasseswithmembers class * {
  public void onPayment*(...);
}
