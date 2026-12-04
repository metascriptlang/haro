import { NeonNode } from "../../../../../../neon/src/render/node";
import { HostPane } from "../../../../surface/surface";
import { Overridable, UserViews } from "../../../userViews";

export function paneHeaderAdapter(
	views: UserViews | null,
): (at: HostPane, stock: () => NeonNode) => NeonNode {
	return (at: HostPane, stock: () => NeonNode): NeonNode =>
		<Overridable views={views} name="paneHeader"
			input={JSON.stringify(at)} fallback={stock} />;
}
