import { element } from "../../../neon/src/macros/ui/element";
import { render, mockHost, mockNode, mockToString, fireEvent, HostNode } from "../../../neon/src/render/host";
import { createSignal } from "../../../neon/src/core/signal";
import { flush } from "../../../neon/src/core/runtime";

const [count, setCount] = createSignal<number>(0);
const root = mockNode("root");
const started = performance.now();
render(
	element(<div><button onPress={(): void => { setCount(count() + 1); }}>add</button><label>{`count ${count()}`}</label></div>),
	mockHost(),
	root as unknown as HostNode,
);
const mounted = performance.now();
console.log(mockToString(root));
fireEvent(root.children[0].children[0], "onPress");
flush();
console.log(mockToString(root));
const before = performance.now();
for (let i = 0; i < 1000; i++) {
	fireEvent(root.children[0].children[0], "onPress");
	flush();
}
const after = performance.now();
console.log(mockToString(root));
console.log(`mount ${(mounted - started).toFixed(3)} ms, press+update ${((after - before) / 1000.0 * 1000.0).toFixed(1)} us`);
