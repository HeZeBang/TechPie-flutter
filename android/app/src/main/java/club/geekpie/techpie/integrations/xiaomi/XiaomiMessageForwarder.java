package club.geekpie.techpie.integrations.xiaomi;

import com.xiaomi.xms.wearable.message.OnMessageReceivedListener;

/** Java boundary accepts malformed Binder nulls despite the SDK's non-null annotations. */
public final class XiaomiMessageForwarder implements OnMessageReceivedListener {
    interface Receiver { void receive(String nodeId, byte[] bytes); }

    private volatile Receiver receiver;

    XiaomiMessageForwarder(Receiver receiver) { this.receiver = receiver; }

    boolean getDetached() { return receiver == null; }

    void detach() { receiver = null; }

    @Override public void onMessageReceived(String nodeId, byte[] bytes) {
        receive(nodeId, bytes);
    }

    void receive(String nodeId, byte[] bytes) {
        if (nodeId == null || bytes == null || bytes.length > 16_384) return;
        Receiver target = receiver;
        if (target != null) target.receive(nodeId, bytes);
    }
}
