import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import I18n from "I18n";

export default class GroupChiefsPanel extends Component {
  @tracked settings = null;
  @tracked sending = false;
  @tracked selectedChiefId = null;

  constructor() {
    super(...arguments);
    this.loadSettings();
  }

  get groupId() {
    return this.args.outletArgs?.model?.id;
  }

  get ownerOptions() {
    if (!this.settings?.owners) {
      return [];
    }
    return this.settings.owners.map((o) => ({
      id: o.id,
      name: o.name ? `${o.username} (${o.name})` : o.username,
      username: o.username,
    }));
  }

  get frequencyOptions() {
    return [
      { id: "weekly",    name: I18n.t("group_chiefs.frequency_weekly") },
      { id: "biweekly",  name: I18n.t("group_chiefs.frequency_biweekly") },
      { id: "monthly",   name: I18n.t("group_chiefs.frequency_monthly") },
    ];
  }

  async loadSettings() {
    if (!this.groupId) {
      return;
    }
    try {
      const data = await ajax(`/group-chiefs/${this.groupId}/settings`);
      this.settings = data;
      this.selectedChiefId = data.chief?.id ?? null;
    } catch (e) {
      popupAjaxError(e);
    }
  }

  async patch(payload) {
    try {
      const data = await ajax(`/group-chiefs/${this.groupId}/settings`, {
        type: "PUT",
        data: payload,
      });
      this.settings = data;
      this.selectedChiefId = data.chief?.id ?? null;
    } catch (e) {
      popupAjaxError(e);
    }
  }

  @action
  toggleEnabled(event) {
    this.patch({ audit_enabled: event.target.checked });
  }

  @action
  setChief(chiefId) {
    this.patch({ chief_user_id: chiefId });
  }

  @action
  setFrequency(freq) {
    this.patch({ audit_frequency: freq });
  }

  @action
  async sendNow() {
    this.sending = true;
    try {
      await ajax(`/group-chiefs/${this.groupId}/send_now`, { type: "POST" });
      // eslint-disable-next-line no-alert
      alert(I18n.t("group_chiefs.send_now_success"));
      this.loadSettings();
    } catch (e) {
      popupAjaxError(e);
    } finally {
      this.sending = false;
    }
  }
}
