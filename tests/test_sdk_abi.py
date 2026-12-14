"""C ABI v2 compatibility, layout, and boundary contract tests for sdk/include/riarc.h."""

from __future__ import annotations

from pathlib import Path
import subprocess
import tempfile
import unittest

from source_boundary import chromium_include_violations


REPO_ROOT = Path(__file__).resolve().parents[1]
HEADER_PATH = REPO_ROOT / "sdk/include/riarc.h"


class SdkAbiContractTests(unittest.TestCase):
    def test_header_has_no_chromium_internal_includes(self):
        self.assertEqual(chromium_include_violations(HEADER_PATH.parent), [])

    def test_c11_and_cpp20_abi_layout_and_backwards_compatibility(self):
        c_probe = r"""
#include <stddef.h>
#include <stdint.h>
#include "riarc.h"

_Static_assert(RI_API_VERSION_2 == 2u, "API version 2 must remain 2");

/* Capability bit positions for the four v2 extensions */
_Static_assert(RI_CAP_DEVTOOLS_PANELS == (1u << 20), "RI_CAP_DEVTOOLS_PANELS bit");
_Static_assert(RI_CAP_PAGE_CAPTURE == (1u << 21), "RI_CAP_PAGE_CAPTURE bit");
_Static_assert(RI_CAP_SECURITY_INFO == (1u << 22), "RI_CAP_SECURITY_INFO bit");
_Static_assert(RI_CAP_NAVIGATION_STACK == (1u << 23), "RI_CAP_NAVIGATION_STACK bit");

/* Enum stability */
_Static_assert(RI_DEVTOOLS_ACTION_TOGGLE == 0, "TOGGLE enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW == 1, "SHOW enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_CONSOLE == 2, "SHOW_CONSOLE enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_NETWORK == 3, "SHOW_NETWORK enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_ELEMENTS == 4, "SHOW_ELEMENTS enum");
_Static_assert(RI_DEVTOOLS_ACTION_INSPECT == 5, "INSPECT enum");

_Static_assert(RI_CAPTURE_VIEWPORT == 0, "CAPTURE_VIEWPORT enum");
_Static_assert(RI_CAPTURE_FULL_PAGE == 1, "CAPTURE_FULL_PAGE enum");
_Static_assert(RI_CAPTURE_PORTRAIT == 2, "CAPTURE_PORTRAIT enum");

_Static_assert(RI_SECURITY_STATE_LOCAL == 0, "SECURITY_STATE_LOCAL enum");
_Static_assert(RI_SECURITY_STATE_SECURE == 1, "SECURITY_STATE_SECURE enum");
_Static_assert(RI_SECURITY_STATE_MIXED == 2, "SECURITY_STATE_MIXED enum");
_Static_assert(RI_SECURITY_STATE_INSECURE == 3, "SECURITY_STATE_INSECURE enum");

/* Struct versioning headers */
_Static_assert(offsetof(ri_capture_options, struct_size) == 0, "capture_options struct_size first");
_Static_assert(offsetof(ri_capture_result, struct_size) == 0, "capture_result struct_size first");
_Static_assert(offsetof(ri_security_info, struct_size) == 0, "security_info struct_size first");
_Static_assert(offsetof(ri_navigation_stack, struct_size) == 0, "navigation_stack struct_size first");

/* Strictly append-only ordering in ri_api_v2 for struct_size backwards compatibility */
_Static_assert(offsetof(ri_api_v2, tab_devtools_action) > offsetof(ri_api_v2, profile_clear_site_cookies),
               "tab_devtools_action must be appended after profile_clear_site_cookies");
_Static_assert(offsetof(ri_api_v2, tab_capture_page) > offsetof(ri_api_v2, tab_devtools_action),
               "tab_capture_page must follow tab_devtools_action");
_Static_assert(offsetof(ri_api_v2, tab_get_security_info) > offsetof(ri_api_v2, tab_capture_page),
               "tab_get_security_info must follow tab_capture_page");
_Static_assert(offsetof(ri_api_v2, tab_get_navigation_stack) > offsetof(ri_api_v2, tab_get_security_info),
               "tab_get_navigation_stack must follow tab_get_security_info");
_Static_assert(offsetof(ri_api_v2, tab_go_to_navigation_index) > offsetof(ri_api_v2, tab_get_navigation_stack),
               "tab_go_to_navigation_index must follow tab_get_navigation_stack");

/* Verify function pointer signatures match public typedefs */
static ri_status stub_devtools(ri_handle t, ri_devtools_action a) { (void)t; (void)a; return RI_OK; }
static ri_status stub_capture(ri_handle t, uint64_t r, const ri_capture_options *o,
                              ri_capture_callback cb, void *ctx) {
	(void)t; (void)r; (void)o; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_security(ri_handle t, ri_security_info_callback cb, void *ctx) {
	(void)t; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_nav_stack(ri_handle t, ri_navigation_stack_callback cb, void *ctx) {
	(void)t; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_nav_jump(ri_handle t, int32_t idx) { (void)t; (void)idx; return RI_OK; }

int main(void) {
	ri_api_v2 api = {0};
	api.struct_size = sizeof(api);
	api.api_version = RI_API_VERSION_2;
	api.tab_devtools_action = stub_devtools;
	api.tab_capture_page = stub_capture;
	api.tab_get_security_info = stub_security;
	api.tab_get_navigation_stack = stub_nav_stack;
	api.tab_go_to_navigation_index = stub_nav_jump;
	return api.struct_size > 0 ? 0 : 1;
}
"""
        cpp_probe = r"""
#include <cstddef>
#include <cstdint>
#include "riarc.h"

static_assert(offsetof(ri_api_v2, tab_devtools_action) > offsetof(ri_api_v2, profile_clear_site_cookies));
static_assert(offsetof(ri_api_v2, tab_capture_page) > offsetof(ri_api_v2, tab_devtools_action));
static_assert(offsetof(ri_api_v2, tab_get_security_info) > offsetof(ri_api_v2, tab_capture_page));
static_assert(offsetof(ri_api_v2, tab_get_navigation_stack) > offsetof(ri_api_v2, tab_get_security_info));
static_assert(offsetof(ri_api_v2, tab_go_to_navigation_index) > offsetof(ri_api_v2, tab_get_navigation_stack));

int main() {
	ri_api_v2 api{};
	api.struct_size = sizeof(api);
	return api.struct_size > 0 ? 0 : 1;
}
"""
        with tempfile.TemporaryDirectory(prefix="riarc-abi-test-") as temp_dir:
            tmp = Path(temp_dir)
            c_src = tmp / "abi_probe.c"
            c_bin = tmp / "abi_probe_c"
            cpp_src = tmp / "abi_probe.cc"
            cpp_bin = tmp / "abi_probe_cpp"
            c_src.write_text(c_probe, encoding="utf-8")
            cpp_src.write_text(cpp_probe, encoding="utf-8")

            c_res = subprocess.run(
                ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
                 f"-I{HEADER_PATH.parent}", str(c_src), "-o", str(c_bin)],
                capture_output=True, text=True,
            )
            self.assertEqual(c_res.returncode, 0, msg=c_res.stderr)
            self.assertEqual(subprocess.run([str(c_bin)]).returncode, 0)

            cpp_res = subprocess.run(
                ["xcrun", "clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror",
                 f"-I{HEADER_PATH.parent}", str(cpp_src), "-o", str(cpp_bin)],
                capture_output=True, text=True,
            )
            self.assertEqual(cpp_res.returncode, 0, msg=cpp_res.stderr)
            self.assertEqual(subprocess.run([str(cpp_bin)]).returncode, 0)


if __name__ == "__main__":
    unittest.main()
