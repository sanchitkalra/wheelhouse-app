package app.demo;

import java.util.List;

public class Handler {
    private static final int LIMIT = 42;

    public String describe(List<String> names) {
        // join with a comma
        return String.join(",", names) + " (" + LIMIT + ")";
    }
}
