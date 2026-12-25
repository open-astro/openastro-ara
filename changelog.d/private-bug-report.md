### Fixed (bug report)
- **"Redact all sensitive items" now takes your names out too** (#1185): the profile in the report still held the observer name, the site name and the time zone. They go now, and so does every secret, serial number or host name that stands in a list. A profile file that is damaged is cleaned by the same rules.
- **The app's own log beside the ZIP is redacted as well** (#1185): it kept the rig's address, computer names and the user name in folder paths, also when you chose to redact. With the other two choices, and with *Save client log*, the log stays as it was.
- **Names that were still in the rig's logs are gone from a redacted report** (#1185): the computer name on every line of the system journal, the login name in the package history, and a user name at the end of a folder path or with a space in it.
- **A version number is no longer taken for a network address** (#1185): "version 10.1.2.3" stays readable in a redacted report.
