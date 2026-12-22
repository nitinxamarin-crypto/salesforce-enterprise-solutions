import { LightningElement, api } from 'lwc';

export default class ShsrShipmentCard extends LightningElement {
    @api value;

    get data() { return this.value || {}; }
    get heading() { return this.data.heading || 'Live Carrier Status'; }
    get providerLabel() { return this.data.providerName || 'External Carrier'; }
    get isSimulated() { return this.data.isSimulated !== false; }
    get errorMessage() { return this.data.errorMessage || ''; }
    get guidanceNote() { return this.data.guidanceNote || ''; }

    get guidanceClass() {
        return this.data.hasUnavailableOrStale
            ? 'sh-alert sh-alert-warn'
            : 'sh-alert sh-alert-info';
    }

    get items() {
        return (this.data.items || []).map((it, idx) => ({
            ...it,
            key: `${it.referenceNumber || 'ship'}-${idx}`,
            pickupLabel: it.hasCarrierPickup ? 'Yes — Carrier Scanned' : 'No — Awaiting Carrier Pickup',
            badgeClass: `sh-status sh-tone-${it.statusTone || 'indigo'}`
        }));
    }
}
