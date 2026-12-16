// Firebase settings for the LinkLocal apps (project linklocal-3760c), read from the Firebase
// console's Android and Apple app configs. Push notifications only; these identify the app to
// Firebase and are not secrets (the API keys are limited to Firebase APIs, and the iOS one to this
// bundle id).
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';

abstract class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform => Platform.isIOS ? ios : android;

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyA6UoajPttVNbveqUc_AAxb89oh3L00IO4',
    appId: '1:737622400010:android:d1943699ea926d8dfe53f3',
    messagingSenderId: '737622400010',
    projectId: 'linklocal-3760c',
    storageBucket: 'linklocal-3760c.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDUvZSXGGmA17-1ogJFCQsL7gfEAa2S0Q0',
    appId: '1:737622400010:ios:ae8b1cae35d81ecafe53f3',
    messagingSenderId: '737622400010',
    projectId: 'linklocal-3760c',
    storageBucket: 'linklocal-3760c.firebasestorage.app',
    iosBundleId: 'com.linklocal.app',
  );
}
