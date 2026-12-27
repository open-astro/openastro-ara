#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Profile.Interfaces;
using System;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Xml;

namespace OpenAstroAra.Profile {

    [Serializable()]
    [DataContract]
    [KnownType(typeof(AstrometrySettings))]
    [KnownType(typeof(CameraSettings))]
    [KnownType(typeof(DomeSettings))]
    [KnownType(typeof(FilterWheelSettings))]
    [KnownType(typeof(FocuserSettings))]
    [KnownType(typeof(GuiderSettings))]
    [KnownType(typeof(ImageFileSettings))]
    [KnownType(typeof(MeridianFlipSettings))]
    [KnownType(typeof(PlateSolveSettings))]
    [KnownType(typeof(TelescopeSettings))]
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Naming", "CA1724:Type names should not match namespaces",
        Justification = "Per the Microsoft CA1724 guidance for shipping libraries: Profile is the central, widely-referenced domain entity of this community-facing library, and the only conflict is the legacy ASP.NET System.Web.Profile namespace, which this headless .NET application does not reference. Renaming would be a breaking change with no real consumer benefit.")]
    public sealed class Profile : SerializableINPC, IProfile {

        /// <summary>
        /// Exclusive locked filestream to read and write the profile
        /// </summary>
        private FileStream? fs;

        public Profile() {
            SetDefaultValues();
            RegisterHandlers();
        }

        public Profile(string name) : this() {
            this.Name = name;
        }

        [OnDeserializing]
        public void OnDeserializing(StreamingContext context) {
            SetDefaultValues();
        }

        [OnDeserialized]
        private void SetValuesOnDeserialized(StreamingContext context) {
            RegisterHandlers();
        }

        /// <summary>
        /// Setting default values prior to deserialization
        /// </summary>
        [System.Diagnostics.CodeAnalysis.MemberNotNull(
            nameof(AstrometrySettings), nameof(CameraSettings), nameof(DomeSettings),
            nameof(FilterWheelSettings), nameof(FocuserSettings), nameof(GuiderSettings),
            nameof(ImageFileSettings), nameof(MeridianFlipSettings), nameof(PlateSolveSettings),
            nameof(TelescopeSettings))]
        private void SetDefaultValues() {
            this.Description = string.Empty;
            AstrometrySettings = new AstrometrySettings();
            CameraSettings = new CameraSettings();
            DomeSettings = new DomeSettings();
            FilterWheelSettings = new FilterWheelSettings();
            FocuserSettings = new FocuserSettings();
            GuiderSettings = new GuiderSettings();
            ImageFileSettings = new ImageFileSettings();
            MeridianFlipSettings = new MeridianFlipSettings();
            PlateSolveSettings = new PlateSolveSettings();
            TelescopeSettings = new TelescopeSettings();
        }

        /// <summary>
        /// Register propertychanged handlers after deserialization is complete
        /// </summary>
        private void RegisterHandlers() {
            AstrometrySettings.PropertyChanged += SettingsChanged;
            CameraSettings.PropertyChanged += SettingsChanged;
            DomeSettings.PropertyChanged += SettingsChanged;
            FilterWheelSettings.PropertyChanged += SettingsChanged;
            FocuserSettings.PropertyChanged += SettingsChanged;
            GuiderSettings.PropertyChanged += SettingsChanged;
            ImageFileSettings.PropertyChanged += SettingsChanged;
            MeridianFlipSettings.PropertyChanged += SettingsChanged;
            PlateSolveSettings.PropertyChanged += SettingsChanged;
            TelescopeSettings.PropertyChanged += SettingsChanged;
        }

        /// <summary>
        /// Call Propertychanged using the name "Settings" to notify the profile manager that a save should be triggered
        /// </summary>
        /// <param name="sender"></param>
        /// <param name="e"></param>
        private void SettingsChanged(object? sender, PropertyChangedEventArgs e) {
            RaisePropertyChanged("Settings");
        }

        /// <summary>
        /// Called by the load after deserializing, so the filter info object reference is
        /// matching with the fw list again
        /// </summary>
        private void MatchFilterSettingsWithFilterList() {
            if (this.PlateSolveSettings.Filter != null) {
                this.PlateSolveSettings.Filter = GetFilterFromList(this.PlateSolveSettings.Filter);
            }
        }

        private FilterInfo? GetFilterFromList(FilterInfo filterToMatch) {
            var filter = this.FilterWheelSettings.FilterWheelFilters.Where((f) => f.Name == filterToMatch.Name).FirstOrDefault();
            if (filter == null) {
                filter = this.FilterWheelSettings.FilterWheelFilters.Where((f) => f.Position == filterToMatch.Position).FirstOrDefault();
                if (filter == null) {
                }
            }
            return filter;
        }

        [DataMember]
        public Guid Id { get; set; } = Guid.NewGuid();

        [DataMember]
        public DateTime LastUsed { get; set; } = DateTime.MinValue;

        private string name = Loc.Instance["LblDefault"];

        [DataMember]
        public string Name {
            get => name;
            set {
                if (name != value) {
                    name = value;
                    RaisePropertyChanged();
                    RaisePropertyChanged("Settings");
                }
            }
        }

        private string description = string.Empty;

        [DataMember]
        public string Description {
            get => description;
            set {
                if (description != value) {
                    description = value;
                    RaisePropertyChanged();
                    RaisePropertyChanged("Settings");
                }
            }
        }

        [IgnoreDataMember]
        public string Location => Path.Combine(CoreUtil.APPLICATIONTEMPPATH, "Profiles", $"{Id}.profile");

        [DataMember]
        public IAstrometrySettings AstrometrySettings { get; set; }

        [DataMember]
        public ICameraSettings CameraSettings { get; set; }

        [DataMember]
        public IDomeSettings DomeSettings { get; set; }

        [DataMember]
        public IFilterWheelSettings FilterWheelSettings { get; set; }

        [DataMember]
        public IFocuserSettings FocuserSettings { get; set; }

        [DataMember]
        public IGuiderSettings GuiderSettings { get; set; }

        [DataMember]
        public IImageFileSettings ImageFileSettings { get; set; }

        [DataMember]
        public IMeridianFlipSettings MeridianFlipSettings { get; set; }

        [DataMember]
        public IPlateSolveSettings PlateSolveSettings { get; set; }

        [DataMember]
        public ITelescopeSettings TelescopeSettings { get; set; }

        /// <summary>
        /// Deep Clone an existing profile, create a new Id and append "Copy" to the name
        /// </summary>
        /// <param name="profileToClone"></param>
        /// <returns>Deeply cloned profile</returns>
        public static IProfile Clone(IProfile profileToClone) {
            using (MemoryStream stream = new MemoryStream()) {
                DataContractSerializer dcs = new DataContractSerializer(typeof(Profile));
                dcs.WriteObject(stream, profileToClone);
                stream.Position = 0;
                var newProfile = (Profile)dcs.ReadObject(stream)!;
                newProfile.Name = newProfile.Name + " Copy";
                newProfile.Id = Guid.NewGuid();
                return newProfile;
            }
        }

        /// <summary>
        /// Read profile file for the given path with a write lock
        /// Deserialize the profile into a new Profile instance
        /// Set LastUsed time for profile to Now and save it
        /// </summary>
        /// <param name="path">path to profile to load</param>
        /// <returns>loaded Profile instance</returns>
        public static IProfile Load(string path) {
            using (MyStopWatch.Measure()) {
                var journal = path + ".journal";
                var backup = path + ".bkp";

                static IProfile LoadProfile(string filePath) {
                    FileStream? fs = null;
                    try {
                        fs = new FileStream(filePath, FileMode.Open, FileAccess.ReadWrite, FileShare.Read);
                        var serializer = new DataContractSerializer(typeof(Profile));
                        var obj = serializer.ReadObject(fs)!;

                        var p = (Profile)obj;
                        p.MatchFilterSettingsWithFilterList();
                        p.fs = fs;

                        p.LastUsed = DateTime.Now;
                        p.Save();

                        return p;
                    } catch (Exception) {
                        fs?.Dispose();
                        throw;
                    }
                }

                try {
                    return LoadProfile(path);
                } catch (IOException ex) when (IsFileInUse(ex)) {
                    throw;
                } catch (Exception ex) {
                    Logger.Error($"Profile failed to load at {path} ", ex);

                    // Try to restore profile from journal file first
                    if (File.Exists(journal)) {
                        try {
                            Logger.Info($"Restoring profile from journal {journal}");
                            File.Move(journal, path, true);
                            return LoadProfile(path);
                        } catch (Exception journalEx) when (journalEx is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                            Logger.Error("Profile restore from journal failed", journalEx);
                        }
                    }

                    // If journal file did not work, try to restore from backup
                    if (File.Exists(backup)) {
                        try {
                            Logger.Info($"Restoring profile from backup {backup}");
                            File.Copy(backup, path, true);
                            return LoadProfile(path);
                        } catch (Exception backupEx) when (backupEx is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                            Logger.Error("Profile restore from backup failed", backupEx);
                        }
                    }

                    throw;
                }
            }
        }

        private static bool IsFileInUse(IOException ex) {
            const int ERROR_SHARING_VIOLATION = 32;
            const int ERROR_LOCK_VIOLATION = 33;

            int hresult = ex.HResult & 0xFFFF;

            return hresult == ERROR_SHARING_VIOLATION || hresult == ERROR_LOCK_VIOLATION;
        }

        /// <summary>
        /// Save via deserialization of the current profile state
        /// </summary>
        public void Save() {
            using (MyStopWatch.Measure()) {
                var journal = Location + ".journal";
                var backup = Location + ".bkp";
                try {
                    // Create or reset file stream
                    if (fs == null) {
                        // When profile is in memory only yet
                        fs = new FileStream(Location, FileMode.Create, FileAccess.ReadWrite, FileShare.Read);
                    } else {
                        fs.Position = 0;
                    }

                    // save profile to journal file
                    using (var journalFs = new FileStream(journal, FileMode.Create, FileAccess.Write, FileShare.None)) {
                        var serializer = new DataContractSerializer(typeof(Profile));
                        serializer.WriteObject(journalFs, this);
                        journalFs.Flush(true);
                    }

                    // make a backup of original file
                    if (fs?.Length > 0) {
                        fs.Flush(true);
                        File.Copy(Location, backup, true);
                    }

                    // release file lock and move journal to actual file
                    fs?.Close();
                    fs?.Dispose();
                    File.Replace(journal, Location, backup);

                    // re-open file for lock
                    fs = new FileStream(Location, FileMode.Open, FileAccess.ReadWrite, FileShare.Read);
                } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                    Logger.Error(ex);

                    // On failure delete the journal
                    if (File.Exists(journal)) {
                        try { File.Delete(journal); } catch (Exception delEx) when (delEx is IOException or UnauthorizedAccessException) { }
                    }

                    // Re-open the file lock in case of failure
                    if (fs == null || !fs.CanWrite) {
                        fs = new FileStream(Location, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
                    }
                }

            }
        }

        public void Dispose() {
            fs?.Dispose();
            GC.SuppressFinalize(this);
        }

        /// <summary>
        /// Peek into the profile file and return meta info
        /// </summary>
        /// <param name="path">path to the profile</param>
        /// <returns>Meta Info of the profile</returns>
        public static ProfileMeta? Peek(string path) {
            using (MyStopWatch.Measure()) {
                var journal = path + ".journal";
                var backup = path + ".bkp";

                static ProfileMeta? LoadProfileMeta(string filePath) {
                    using (var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                        var serializer = new DataContractSerializer(typeof(ProfileMetaProxy), new DataContractSerializerSettings {
                            RootName = new XmlDictionary().Add("Profile"),
                            RootNamespace = new XmlDictionary().Add("http://schemas.datacontract.org/2004/07/OpenAstroAra.Profile")
                        });
                        var obj = serializer.ReadObject(fs)!;
                        var p = (ProfileMetaProxy)obj;
                        return new ProfileMeta() {
                            Id = p.Id,
                            Name = p.Name,
                            Description = p.Description,
                            Location = filePath,
                            LastUsed = p.LastUsed
                        };
                    }
                }

                try {
                    return LoadProfileMeta(path);
                } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                    Logger.Error($"Profile failed to load at {path} ", ex);

                    // Try to restore profile from journal file first
                    if (File.Exists(journal)) {
                        try {
                            Logger.Info($"Restoring profile from journal {journal}");
                            File.Move(journal, path, true);
                            return LoadProfileMeta(path);
                        } catch (Exception journalEx) when (journalEx is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                            Logger.Error("Profile restore from journal failed", journalEx);
                        }
                    }

                    // If journal file did not work, try to restore from backup
                    if (File.Exists(backup)) {
                        try {
                            Logger.Info($"Restoring profile from backup {backup}");
                            File.Copy(backup, path, true);
                            return LoadProfileMeta(path);
                        } catch (Exception backupEx) when (backupEx is IOException or UnauthorizedAccessException or SerializationException or XmlException) {
                            Logger.Error("Profile restore from backup failed", backupEx);
                        }
                    }
                }
                return null;
            }
        }

        /// <summary>
        /// Delete a profile for the given location
        /// </summary>
        /// <param name="info">Profile meta info containing the profile location to delete</param>
        /// <returns>1: success; 0: failed - most likely profile is in use</returns>
        public static bool Remove(ProfileMeta info) {
            using (MyStopWatch.Measure()) {
                try {
                    File.Delete(info.Location);
                } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                    Logger.Debug(ex.Message + Environment.NewLine + ex.StackTrace);
                    return false;
                }
                return true;
            }
        }
    }
}