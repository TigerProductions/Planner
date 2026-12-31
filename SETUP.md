# Planner setup (Firebase)

1. Create a free Firebase project at https://console.firebase.google.com
2. Add a Web app and copy the config object.
3. Paste the config into FIREBASE_CONFIG at the top of index.html.
4. Enable Anonymous sign-in under Authentication → Sign-in method.
5. Create a Firestore database (start in production mode).
6. Paste the rules from firestore.rules into Firestore → Rules and publish.
7. Create these composite indexes when the console asks (or create them now):
   - groups: organizer_id ASC, created_at DESC
   - members: group_id ASC, created_at ASC
   - options: group_id ASC, rank ASC
8. Commit and push to main. Netlify will redeploy.

The config in the browser is public. The security rules in firestore.rules control who can read and write.
