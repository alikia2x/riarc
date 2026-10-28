#include "riarc.h"

extern "C" int riarc_contract_start(const ri_api_v1 *api);
extern "C" void riarc_contract_stop(void);

namespace {
const ri_api_v2 *api;
ri_status info(ri_sdk_info *value) {
	ri_status status = api->get_info(value);
	if (status == RI_OK)
		value->api_version = RI_API_VERSION;
	return status;
}
ri_status attach(ri_handle tab, void *view) {
	return view ? api->tab_attach(tab, view) : api->tab_detach(tab);
}
ri_status reload(ri_handle tab) {
	return api->tab_reload(tab, 0);
}
ri_api_v1 compatibility{};
} // namespace

extern "C" __attribute__((visibility("default"))) int
riarc_client_start_v2(const ri_api_v2 *table) {
	if (!table || table->api_version != RI_API_VERSION_2 || table->struct_size < sizeof(*table))
		return 1;
	ri_sdk_info metadata{};
	metadata.struct_size = sizeof(metadata);
	if (table->get_info(&metadata) != RI_OK || metadata.api_version != RI_API_VERSION_2)
		return 2;
	api = table;
	compatibility = {sizeof(compatibility),
					 RI_API_VERSION,
					 info,
					 api->set_event_callback,
					 api->profile_open,
					 api->profile_close,
					 api->tab_create,
					 api->tab_close,
					 attach,
					 api->tab_set_visible,
					 api->tab_focus,
					 api->tab_navigate,
					 api->tab_back,
					 api->tab_forward,
					 reload,
					 api->tab_evaluate_javascript,
					 api->request_quit};
	return riarc_contract_start(&compatibility);
}
extern "C" __attribute__((visibility("default"))) void riarc_client_stop() {
	riarc_contract_stop();
}
