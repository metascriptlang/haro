import { element } from "../../../neon/src/macros/ui/element";
import { View, Pressable, Text } from "../../../neon/src/components/primitives";
import { createSignal } from "../../../neon/src/core/signal";
import { NeonNode } from "../../../neon/src/render/node";

export function Panel(label: string): NeonNode {
	const [count, setCount] = createSignal<number>(0);
	return element(
		<View style={{ width: 200, height: 40, flexDirection: "row" }}>
			<Pressable
				style={{ width: 80, height: 40, backgroundColor: "#335577" }}
				onPress={(): void => { setCount(count() + 1); }}
			/>
			<Text>{`${label} ${count()}`}</Text>
		</View>
	);
}
