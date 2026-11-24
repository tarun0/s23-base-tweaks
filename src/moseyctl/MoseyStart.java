import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ServiceManager;

public class MoseyStart {
    private static final String SVC = "com.google.android.moseyservice.IMoseyService/default";
    private static final String DESC = "com.google.android.moseyservice.IMoseyService";

    /** Same bytes as Parcel.writeInterfaceToken(): a UTF-16 descriptor followed by 0. */
    private static void token(Parcel d) {
        d.writeString(DESC);
        d.writeInt(0);
    }

    public static void main(String[] args) throws Exception {
        String mode = args.length > 0 ? args[0] : "version";
        IBinder b = ServiceManager.getService(SVC);
        if (b == null) {
            System.err.println("no service " + SVC);
            System.exit(2);
        }
        if (mode.equals("version")) {
            Parcel d = Parcel.obtain();
            Parcel r = Parcel.obtain();
            token(d);
            boolean ok = b.transact(0xFFFFFF, d, r, 0);
            r.readException();
            System.out.println("transact=" + ok + " version=" + r.readInt());
            r.recycle();
            d.recycle();
            return;
        }
        if (mode.equals("stop")) {
            Parcel d = Parcel.obtain();
            Parcel r = Parcel.obtain();
            token(d);
            int s = d.dataPosition();
            d.writeInt(0);
            int e = d.dataPosition();
            d.setDataPosition(s);
            d.writeInt(e - s);
            d.setDataPosition(e);
            boolean ok = b.transact(2, d, r, 0);
            r.readException();
            System.out.println("stop transact=" + ok);
            r.recycle();
            d.recycle();
            return;
        }
        // start: cmt { int[] fds; IBinder callback; int c = Integer.MAX_VALUE }
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        token(d);
        int s = d.dataPosition();
        d.writeInt(0);
        d.writeIntArray(new int[0]);
        d.writeStrongBinder(new Binder());
        d.writeInt(Integer.MAX_VALUE);
        int e = d.dataPosition();
        d.setDataPosition(s);
        d.writeInt(e - s);
        d.setDataPosition(e);
        boolean ok = b.transact(1, d, r, 0);
        r.readException();
        System.out.println("start transact=" + ok);
        r.recycle();
        d.recycle();
    }
}
