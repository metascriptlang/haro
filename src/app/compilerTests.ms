// The tests of this package whose modules embed msc: build.ms links them into
// one binary, which holds no other package's tests, and runs one process per
// file. A test file that embeds msc and is named in no such index goes over the
// memory its own node declares, and that fails the gate.
import "./agentStripReloadTest";
import "./components/features/workspace/guestSlotsTest";
import "./configCheck/configWatchTest";
import "./configWatch";
import "./quietAgentsTest";
import "./views/guestPopupTest";
import "./views/shippedPiecesTest";
import "./views/userViewsTest";
import "./views/viewCommandsTest";
import "./views/viewMachineTest";
import "./views/viewSurfaceTest";
import "./workspaceView/appWindowTest";
