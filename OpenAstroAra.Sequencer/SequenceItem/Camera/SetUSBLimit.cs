using Newtonsoft.Json;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Camera {
    /// <summary>NINA's USB-traffic limit. ASCOM Alpaca has no such camera setting and Ara reaches cameras no other way
    /// (ADR 0003), so an imported plan keeps the step and the step always says why it did nothing.</summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class SetUSBLimit : SequenceItem, IValidatable, IEstimatesOwnDuration {
        public SetUSBLimit() {
        }

        private SetUSBLimit(SetUSBLimit cloneMe) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new SetUSBLimit(this) {
                USBLimit = USBLimit
            };
        }

        [JsonProperty]
        public int USBLimit { get; set; } = 0;

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, Loc.Instance["Lbl_SequenceItem_Validation_CannotSetUSBLimit"]);
        }

        public bool Validate() {
            Issues = new List<string> { Loc.Instance["Lbl_SequenceItem_Validation_CannotSetUSBLimit"] };
            return false;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override TimeSpan GetEstimatedDuration() {
            return TimeSpan.Zero;
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SetUSBLimit)}, USBLimit: {USBLimit}";
        }
    }
}