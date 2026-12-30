### Fixed
- **The notes "turn the camera" before the start no longer stay away after one lost request** (#2362): the app asks Ara Server if its plans wait for the camera. When that request failed, the app treated the server as an older one. Now it asks again, with longer waits each time.
