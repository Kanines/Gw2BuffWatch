// Decompiles chosen functions, plus their callers and callees, into text files (plan step 1.3).
//
// Usage (headless, through run-script.ps1):
//   DecompileFunctions.java <functions file> <output folder> [depth=1] [max functions=300]
//
// Functions file: one function per line, as an address inside it or a function name; '#' starts a comment and
// anything after the first word is a label, e.g.
//   0x9B4800        build ID getter       (an RVA: values below the image base are taken as RVAs)
//   0x1409B4800                           (an absolute address)
//   FUN_1409b4800
// depth: how many levels of callers and of callees to add around each seed (0 = only the seeds; 1-2 is useful).
// Functions with very many callers or callees (logging, allocators, assert handlers) are listed but not expanded.
//
// Output: one file per function, <RVA>_<name>.c, with a header (where it came from, callers, callees), the
// decompiled C, and the disassembly with instruction bytes (the evidence for offsets and signatures); plus index.md.
// @category GW2BuffWatch

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileOptions;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.Instruction;

public class DecompileFunctions extends GhidraScript {

    private static final int EXPAND_LIMIT = 40;        // don't expand a function with more callers / callees than this
    private static final int DECOMPILE_TIMEOUT_S = 120;

    private static final class Entry {
        final Function function;
        final String relation; // "seed", "caller (depth 1) of X", "callee (depth 2) of Y"
        final int depth;
        String file;
        boolean decompiled;

        Entry(Function function, String relation, int depth) {
            this.function = function;
            this.relation = relation;
            this.depth = depth;
        }
    }

    private long imageBase;

    @Override
    protected void run() throws Exception {
        String[] args = getScriptArgs();
        if (args.length < 2) {
            throw new IllegalArgumentException(
                "usage: DecompileFunctions.java <functions file> <output folder> [depth=1] [max functions=300]");
        }
        Path seedsFile = Path.of(args[0]);
        Path outDir = Path.of(args[1]);
        int depth = args.length > 2 ? Integer.parseInt(args[2]) : 1;
        int maxFunctions = args.length > 3 ? Integer.parseInt(args[3]) : 300;
        imageBase = currentProgram.getImageBase().getOffset();

        // ---- Seeds -----------------------------------------------------------------------------------------------
        Map<Function, Entry> entries = new LinkedHashMap<>();
        List<String> unresolved = new ArrayList<>();
        for (String line : readList(seedsFile)) {
            String[] parts = line.split("\\s+", 2);
            Function function = resolve(parts[0]);
            if (function == null) {
                unresolved.add(line);
                continue;
            }
            String relation = parts.length > 1 ? "seed: " + parts[1] : "seed";
            entries.putIfAbsent(function, new Entry(function, relation, 0));
        }
        List<Function> seeds = new ArrayList<>(entries.keySet());

        // ---- Callers and callees, breadth first, each direction separately -------------------------------------
        List<String> notExpanded = new ArrayList<>();
        for (boolean callers : new boolean[] {true, false}) {
            Deque<Entry> queue = new ArrayDeque<>();
            for (Function seed : seeds) {
                queue.add(entries.get(seed));
            }
            while (!queue.isEmpty() && entries.size() < maxFunctions) {
                monitor.checkCancelled();
                Entry current = queue.poll();
                int level = current.depth;
                if (level >= depth) {
                    continue;
                }
                Set<Function> next = callers ? current.function.getCallingFunctions(monitor)
                                             : current.function.getCalledFunctions(monitor);
                if (next.size() > EXPAND_LIMIT) {
                    notExpanded.add(String.format("`%s` `%s`: %d %s", rva(current.function.getEntryPoint()),
                        current.function.getName(), next.size(), callers ? "callers" : "callees"));
                    continue;
                }
                for (Function f : next) {
                    Function real = f.isThunk() ? f.getThunkedFunction(true) : f;
                    if (real == null || real.isExternal() || entries.containsKey(real)) {
                        continue;
                    }
                    if (entries.size() >= maxFunctions) {
                        break;
                    }
                    String relation = String.format("%s (depth %d) of `%s`", callers ? "caller" : "callee", level + 1,
                        current.function.getName());
                    Entry entry = new Entry(real, relation, level + 1);
                    entries.put(real, entry);
                    queue.add(entry);
                }
            }
        }

        // ---- Decompile and write ---------------------------------------------------------------------------------
        Files.createDirectories(outDir);
        DecompInterface decompiler = new DecompInterface();
        DecompileOptions options = new DecompileOptions();
        options.grabFromProgram(currentProgram);
        decompiler.setOptions(options);
        decompiler.toggleCCode(true);
        decompiler.setSimplificationStyle("decompile");
        if (!decompiler.openProgram(currentProgram)) {
            throw new IllegalStateException("decompiler failed to start: " + decompiler.getLastMessage());
        }
        try {
            for (Entry entry : entries.values()) {
                monitor.checkCancelled();
                Function f = entry.function;
                entry.file = rva(f.getEntryPoint()) + "_" + f.getName().replaceAll("[^A-Za-z0-9_.-]", "_") + ".c";
                DecompileResults result = decompiler.decompileFunction(f, DECOMPILE_TIMEOUT_S, monitor);
                entry.decompiled = result != null && result.decompileCompleted();
                String code = entry.decompiled ? result.getDecompiledFunction().getC()
                    : "/* decompilation failed: " + (result != null ? result.getErrorMessage() : "no result") + " */\n";
                Files.writeString(outDir.resolve(entry.file), header(entry) + code + disassembly(f),
                    StandardCharsets.UTF_8);
            }
        }
        finally {
            decompiler.dispose();
        }

        Files.writeString(outDir.resolve("index.md"), index(seedsFile, entries, unresolved, notExpanded, depth, maxFunctions),
            StandardCharsets.UTF_8);
        long failed = entries.values().stream().filter(e -> !e.decompiled).count();
        println(String.format("%d seed(s), %d function(s) written (%d failed to decompile), %d unresolved, %d not expanded",
            seeds.size(), entries.size(), failed, unresolved.size(), notExpanded.size()));
        println("DecompileFunctions: done -> " + outDir.resolve("index.md"));
    }

    // ---- Resolving input -----------------------------------------------------------------------------------------

    private Function resolve(String token) {
        if (token.matches("(?i)(0x)?[0-9a-f]+")) {
            long value = Long.parseUnsignedLong(token.replaceFirst("(?i)^0x", ""), 16);
            if (value < imageBase) {
                value += imageBase; // an RVA
            }
            Address address = currentProgram.getAddressFactory().getDefaultAddressSpace().getAddress(value);
            Function f = getFunctionContaining(address);
            if (f == null && currentProgram.getMemory().getExecuteSet().contains(address)) {
                // Code reachable only through a method table: analysis runs without "Create Address Tables", so Ghidra
                // may not have found it. Create it here; run-script.ps1 is read-only, so the project does not change.
                disassemble(address);
                f = createFunction(address, null);
            }
            if (f != null) {
                return f;
            }
        }
        List<Function> byName = getGlobalFunctions(token);
        return byName.isEmpty() ? null : byName.get(0);
    }

    // ---- Output --------------------------------------------------------------------------------------------------

    private String header(Entry entry) {
        Function f = entry.function;
        StringBuilder out = new StringBuilder();
        out.append("// ").append(f.getName()).append(" at ").append(rva(f.getEntryPoint())).append(" (RVA), ")
           .append(f.getBody().getNumAddresses()).append(" bytes\n");
        out.append("// Prototype: ").append(f.getPrototypeString(false, false)).append('\n');
        out.append("// Included as: ").append(entry.relation.replace("`", "")).append('\n');
        out.append("// Callers: ").append(names(f.getCallingFunctions(monitor))).append('\n');
        out.append("// Callees: ").append(names(f.getCalledFunctions(monitor))).append("\n\n");
        return out.toString();
    }

    private String names(Set<Function> functions) {
        List<String> list = functions.stream()
            .sorted(Comparator.comparing(Function::getEntryPoint))
            .map(f -> f.getName() + " " + rva(f.getEntryPoint()))
            .toList();
        if (list.size() > 25) {
            return list.size() + " functions, first 25: " + String.join(", ", list.subList(0, 25));
        }
        return list.isEmpty() ? "none" : String.join(", ", list);
    }

    private String disassembly(Function f) {
        StringBuilder out = new StringBuilder("\n/* Disassembly (RVA, bytes, instruction)\n");
        for (Instruction instruction : currentProgram.getListing().getInstructions(f.getBody(), true)) {
            StringBuilder bytes = new StringBuilder();
            try {
                for (byte b : instruction.getBytes()) {
                    bytes.append(String.format("%02X ", b & 0xFF));
                }
            }
            catch (Exception e) {
                bytes.append("?? ");
            }
            out.append(String.format("%-12s %-36s %s%n", rva(instruction.getAddress()), bytes.toString().trim(),
                instruction));
        }
        return out.append("*/\n").toString();
    }

    private String index(Path seedsFile, Map<Function, Entry> entries, List<String> unresolved, List<String> notExpanded,
            int depth, int maxFunctions) {
        StringBuilder out = new StringBuilder();
        out.append("# Decompiled functions: ").append(seedsFile.getFileName()).append("\n\n");
        out.append("Program `").append(currentProgram.getDomainFile().getPathname()).append("`, image base `")
           .append(hex(imageBase)).append("`, depth ").append(depth).append(", at most ").append(maxFunctions)
           .append(" functions. Generated by `DecompileFunctions.java`.\n\n");
        out.append("| RVA | Function | Size | Included as | File |\n| --- | --- | --- | --- | --- |\n");
        for (Entry e : entries.values()) {
            out.append("| `").append(rva(e.function.getEntryPoint())).append("` | `").append(e.function.getName())
               .append("` | ").append(e.function.getBody().getNumAddresses()).append(" | ").append(e.relation)
               .append(" | [").append(e.file).append("](").append(e.file).append(")")
               .append(e.decompiled ? "" : " (decompile failed)").append(" |\n");
        }
        if (entries.size() >= maxFunctions) {
            out.append("\nStopped at the limit of ").append(maxFunctions).append(" functions.\n");
        }
        if (!notExpanded.isEmpty()) {
            out.append("\n## Not expanded (more than ").append(EXPAND_LIMIT).append(" callers or callees)\n\n");
            notExpanded.forEach(s -> out.append("- ").append(s).append('\n'));
        }
        if (!unresolved.isEmpty()) {
            out.append("\n## Not found\n\n");
            unresolved.forEach(s -> out.append("- `").append(s).append("`\n"));
        }
        return out.toString();
    }

    // ---- Helpers ---------------------------------------------------------------------------------------------------

    private static List<String> readList(Path file) throws Exception {
        List<String> items = new ArrayList<>();
        for (String line : Files.readAllLines(file, StandardCharsets.UTF_8)) {
            int comment = line.indexOf('#');
            String item = (comment >= 0 ? line.substring(0, comment) : line).strip();
            if (!item.isEmpty()) {
                items.add(item);
            }
        }
        return items;
    }

    private String rva(Address address) {
        return hex(address.getOffset() - imageBase);
    }

    private static String hex(long value) {
        return String.format("0x%X", value);
    }
}
