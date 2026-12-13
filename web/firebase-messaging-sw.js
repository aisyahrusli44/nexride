// NexRide admin: background push notifications (browser tab closed or hidden).
// Firebase shows the notification itself (title, body, NexRide icon, badge)
// and opens the linked admin page when it is clicked.
// Config comes from firebase_config.js (git-ignored).
importScripts('https://www.gstatic.com/firebasejs/13.1.0/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/13.1.0/firebase-messaging-compat.js');
importScripts('firebase_config.js');

if (self.NEXRIDE_FIREBASE && self.NEXRIDE_FIREBASE.apiKey) {
  firebase.initializeApp(self.NEXRIDE_FIREBASE);
  firebase.messaging();
}

// Click on a notification without a link: open the Notifications page.
self.addEventListener('notificationclick', function (event) {
  var link = event.notification && event.notification.data &&
    event.notification.data.FCM_MSG && event.notification.data.FCM_MSG.fcmOptions &&
    event.notification.data.FCM_MSG.fcmOptions.link;
  if (link) return; // Firebase opens fcm_options.link
  event.notification.close();
  event.waitUntil(clients.openWindow('/notifications'));
});
