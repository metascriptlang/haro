import { tailnetHost } from "./address";
import { TailnetFault } from "./identity";
import { faultOf } from "./rig";

test "tailnet addresses with a port pass and every other remote is refused" {
	assert tailnetHost("100.100.1.2:5000").ok;
	assert tailnetHost("100.64.0.0:1").ok;
	assert tailnetHost("100.127.255.255:65535").ok;
	assert tailnetHost("[fd7a:115c:a1e0::1:2]:5000").ok;
	assert tailnetHost("[FD7A:115C:A1E0:ab12::1]:22").ok;
	const refused = [
		"192.168.1.2:22",
		"100.63.255.255:22",
		"100.128.0.1:22",
		"10.100.64.1:22",
		"100.64.0.1",
		"100.64.0.1:0",
		"100.64.0.1:65536",
		"100.64.0.1:x",
		"100.064.0.1:22",
		"100.64.0.256:22",
		"100.64.0:22",
		"0.0.0.0:22",
		"[fd7a:115c:a1e1::1]:22",
		"[::ffff:100.64.0.1]:22",
		"[fd7a:115c:a1e0::1%en0]:22",
		"fd7a:115c:a1e0::1:22",
		"[fd7a:115c:a1e0::1]",
		"",
	];
	for (const remote of refused) {
		assert faultOf(tailnetHost(remote)) == TailnetFault.NotTailnetAddress;
	}
}
