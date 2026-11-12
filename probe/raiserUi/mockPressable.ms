import { render, mockHost, mockNode, mockToString, fireEvent, HostNode } from "../../../neon/src/render/host";
import { flush } from "../../../neon/src/core/runtime";
import { Panel } from "./panel";

const root = mockNode("root");
render(Panel("mock"), mockHost(), root as unknown as HostNode);
const pressable = root.children[0].children[0];
console.log(pressable.events.map((e) => e.name).join(","));
for (const e of pressable.events) {
	fireEvent(pressable, e.name);
	flush();
	console.log(`${e.name}: ${mockToString(root.children[0].children[1])}`);
}
