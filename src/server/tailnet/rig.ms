import { TailnetError, TailnetFault, TailnetSelf } from "./identity";

export const TESTDATA = "src/server/testdata/";

export const ME: TailnetSelf = {
	ipv4: "100.100.1.1",
	ipv6: "fd7a:115c:a1e0::1:1",
	userId: 7000000000000001,
	loginName: "person@example.com",
	hostName: "studio",
	tagged: false,
};

export function faultOf<T>(r: Result<T, TailnetError>): TailnetFault | null {
	return r.ok ? null : r.error.fault;
}
