const config = {
	fmt: { printWidth: 80, useTabs: true },
	globalImports: ["../../../neon/src/converters"],
	defines: { voidSprites: true, voidShaper: true, voidColourEmoji: true },
	deps: { neon: "file:../../../neon", void: "file:../../../void", ion: "file:../../../ion" },
};
export default config;
