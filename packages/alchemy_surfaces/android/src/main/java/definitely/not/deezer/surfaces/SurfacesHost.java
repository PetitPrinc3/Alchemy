package definitely.not.deezer.surfaces;

/** Implemented by the application: starts the local server that the player reads from. */
public interface SurfacesHost {
    void startServer(String account);
}
