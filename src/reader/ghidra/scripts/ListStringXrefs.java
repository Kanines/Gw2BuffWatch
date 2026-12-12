// Lists the functions that reference strings containing given anchor texts (plan step 1.3).
//
// Usage (headless, through run-script.ps1):
//   ListStringXrefs.java <anchors file> <output folder>
//
// Anchors file: one anchor per line; '#' starts a comment. An anchor matches every string that CONTAINS it, stored
// as ASCII or as UTF-16 (e.g. "CombatBuff.cpp" matches a full assertion source path). The search reads memory
// directly, so it also finds strings that Ghidra's analysis did not define.
//
// Output, named after the anchors file:
//   <name>.xrefs.tsv  one row per reference (for other scripts and tools)
//   <name>.xrefs.md   readable: per anchor its strings and referencing functions, then functions that reference
//                     several anchors (often the most interesting ones)
// Addresses are written as absolute addresses and as RVAs (offset from the image base, what the reader uses).
// @category GW2BuffWatch

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.address.AddressIterator;
import ghidra.program.model.address.AddressRange;
import ghidra.program.model.address.AddressSet;
import ghidra.program.model.address.AddressSetView;
import ghidra.program.model.listing.Data;
import ghidra.program.model.listing.Function;
import ghidra.program.model.mem.Memory;
import ghidra.program.model.mem.MemoryAccessException;
import ghidra.program.model.symbol.Reference;
import ghidra.program.model.symbol.ReferenceManager;

public class ListStringXrefs extends GhidraScript {

    private static final int MAX_STRING_LENGTH = 2048;   // characters, when looking for a string's start or end
    private static final int MAX_HITS_PER_ANCHOR = 1000; // memory matches per anchor and encoding

    private record FoundString(Address start, String text, boolean wide) {
        Address end() {
            return start.add(Math.max(0, text.length() * (wide ? 2 : 1) - 1));
        }
        // The text from 'target' on (a reference may point into the string, e.g. at a merged tail).
        String textFrom(Address target) {
            int skip = (int) (target.subtract(start) / (wide ? 2 : 1));
            return skip > 0 && skip < text.length() ? text.substring(skip) : text;
        }
    }
    // 'target' is where the reference points: usually the string start, sometimes a later character.
    private record Xref(String anchor, FoundString string, Address target, Address from, Function function) {}

    private Memory memory;
    private long imageBase;

    @Override
    protected void run() throws Exception {
        String[] args = getScriptArgs();
        if (args.length < 2) {
            throw new IllegalArgumentException("usage: ListStringXrefs.java <anchors file> <output folder>");
        }
        Path anchorsFile = Path.of(args[0]);
        Path outDir = Path.of(args[1]);
        List<String> anchors = readList(anchorsFile);
        if (anchors.isEmpty()) {
            throw new IllegalArgumentException("no anchors in " + anchorsFile);
        }

        memory = currentProgram.getMemory();
        imageBase = currentProgram.getImageBase().getOffset();
        AddressSetView searchSet = memory.getLoadedAndInitializedAddressSet();

        Map<String, List<FoundString>> stringsByAnchor = new LinkedHashMap<>();
        List<Xref> xrefs = new ArrayList<>();
        for (String anchor : anchors) {
            monitor.checkCancelled();
            Map<Address, FoundString> found = new TreeMap<>();
            for (boolean wide : new boolean[] {false, true}) {
                byte[] pattern = anchor.getBytes(wide ? StandardCharsets.UTF_16LE : StandardCharsets.US_ASCII);
                for (Address hit : findAll(searchSet, pattern)) {
                    FoundString string = readEnclosingString(hit, wide);
                    if (string != null) {
                        found.putIfAbsent(string.start(), string);
                    }
                }
            }
            stringsByAnchor.put(anchor, new ArrayList<>(found.values()));
            // References to any byte of the string: the start found by walking back can include a stray printable
            // byte before the real string, and code may point at a merged tail of it.
            ReferenceManager references = currentProgram.getReferenceManager();
            for (FoundString string : found.values()) {
                AddressIterator targets =
                    references.getReferenceDestinationIterator(new AddressSet(string.start(), string.end()), true);
                for (Address target : targets) {
                    for (Reference ref : references.getReferencesTo(target)) {
                        xrefs.add(new Xref(anchor, string, target, ref.getFromAddress(),
                            getFunctionContaining(ref.getFromAddress())));
                    }
                }
            }
            println(String.format("%-50s %4d string(s), %4d reference(s)", quote(anchor), found.size(),
                xrefs.stream().filter(x -> x.anchor().equals(anchor)).count()));
        }

        Files.createDirectories(outDir);
        String baseName = anchorsFile.getFileName().toString().replaceFirst("\\.[^.]*$", "");
        Path tsv = outDir.resolve(baseName + ".xrefs.tsv");
        Path md = outDir.resolve(baseName + ".xrefs.md");
        Files.writeString(tsv, toTsv(xrefs), StandardCharsets.UTF_8);
        Files.writeString(md, toMarkdown(anchorsFile, stringsByAnchor, xrefs), StandardCharsets.UTF_8);
        println("ListStringXrefs: done, " + anchors.size() + " anchor(s), " + xrefs.size() + " reference(s) -> " + md);
    }

    // ---- Searching -------------------------------------------------------------------------------------------------

    private List<Address> findAll(AddressSetView set, byte[] pattern) throws Exception {
        List<Address> hits = new ArrayList<>();
        for (AddressRange range : set) {
            Address from = range.getMinAddress();
            while (from != null && from.compareTo(range.getMaxAddress()) <= 0 && hits.size() < MAX_HITS_PER_ANCHOR) {
                monitor.checkCancelled();
                Address hit = memory.findBytes(from, range.getMaxAddress(), pattern, null, true, monitor);
                if (hit == null) {
                    break;
                }
                hits.add(hit);
                from = hit.next();
            }
        }
        return hits;
    }

    // Finds the start of the string around a match: the start of a string Ghidra defined there, or else the first
    // character after the previous non-printable one. Then reads forward to the terminating zero. Returns null if the
    // match is not inside a plain zero-terminated string.
    private FoundString readEnclosingString(Address hit, boolean wide) {
        int unit = wide ? 2 : 1;
        try {
            Address start = hit;
            Data defined = currentProgram.getListing().getDefinedDataContaining(hit);
            if (defined != null && defined.hasStringValue()) {
                start = defined.getMinAddress();
            }
            else {
                for (int i = 0; i < MAX_STRING_LENGTH; i++) {
                    Address previous = start.subtract(unit);
                    if (!memory.contains(previous) || !isPrintable(readChar(previous, wide))) {
                        break;
                    }
                    start = previous;
                }
            }
            StringBuilder text = new StringBuilder();
            Address cursor = start;
            for (int i = 0; i < MAX_STRING_LENGTH; i++) {
                int c = readChar(cursor, wide);
                if (c == 0) {
                    return new FoundString(start, text.toString(), wide);
                }
                if (!isPrintable(c)) {
                    return null;
                }
                text.append((char) c);
                cursor = cursor.add(unit);
            }
            return new FoundString(start, text.toString(), wide); // longer than the limit: keep what we read
        }
        catch (MemoryAccessException | ghidra.program.model.address.AddressOutOfBoundsException e) {
            return null;
        }
    }

    private int readChar(Address address, boolean wide) throws MemoryAccessException {
        return wide ? (memory.getShort(address, false) & 0xFFFF) : (memory.getByte(address) & 0xFF);
    }

    private static boolean isPrintable(int c) {
        return (c >= 0x20 && c < 0x7F) || c == '\t';
    }

    // ---- Output ----------------------------------------------------------------------------------------------------

    private String toTsv(List<Xref> xrefs) {
        StringBuilder out = new StringBuilder(
            "anchor\ttarget_rva\tencoding\tfrom_rva\tfunction_rva\tfunction_name\tstring\n");
        for (Xref x : xrefs) {
            out.append(x.anchor()).append('\t')
               .append(rva(x.target())).append('\t')
               .append(x.string().wide() ? "utf16" : "ascii").append('\t')
               .append(rva(x.from())).append('\t')
               .append(x.function() != null ? rva(x.function().getEntryPoint()) : "").append('\t')
               .append(x.function() != null ? x.function().getName() : "").append('\t')
               .append(x.string().textFrom(x.target()).replace('\t', ' ')).append('\n');
        }
        return out.toString();
    }

    private String toMarkdown(Path anchorsFile, Map<String, List<FoundString>> stringsByAnchor, List<Xref> xrefs) {
        StringBuilder out = new StringBuilder();
        out.append("# String references: ").append(anchorsFile.getFileName()).append("\n\n");
        out.append("Program `").append(currentProgram.getDomainFile().getPathname()).append("`, image base `")
           .append(hex(imageBase)).append("`. Generated by `ListStringXrefs.java`.\n\n");

        for (Map.Entry<String, List<FoundString>> entry : stringsByAnchor.entrySet()) {
            String anchor = entry.getKey();
            out.append("## ").append(quote(anchor)).append("\n\n");
            if (entry.getValue().isEmpty()) {
                out.append("Not found in memory.\n\n");
                continue;
            }
            for (FoundString string : entry.getValue()) {
                List<Xref> refs = xrefs.stream().filter(x -> x.anchor().equals(anchor) && x.string() == string).toList();
                // Show the string from the first referenced address (drops a stray byte the walk-back included).
                Address shown = refs.stream().map(Xref::target).min(Address::compareTo).orElse(string.start());
                out.append("- `").append(rva(shown)).append("` ").append(string.wide() ? "(UTF-16) " : "")
                   .append('`').append(string.textFrom(shown).replace("`", "'")).append("`: ")
                   .append(refs.isEmpty() ? "no references found" : refs.size() + " reference(s)").append('\n');
                for (Xref x : refs) {
                    out.append("  - from `").append(rva(x.from())).append("` in ")
                       .append(x.function() != null
                           ? "`" + x.function().getName() + "` (`" + rva(x.function().getEntryPoint()) + "`)"
                           : "no function (data or undefined code)");
                    if (!x.target().equals(shown)) {
                        out.append(", pointing at `").append(rva(x.target())).append("`: `")
                           .append(x.string().textFrom(x.target()).replace("`", "'")).append('`');
                    }
                    out.append('\n');
                }
            }
            out.append('\n');
        }

        // Functions that reference more than one anchor.
        Map<Function, Set<String>> anchorsByFunction = new LinkedHashMap<>();
        for (Xref x : xrefs) {
            if (x.function() != null) {
                anchorsByFunction.computeIfAbsent(x.function(), f -> new LinkedHashSet<>()).add(x.anchor());
            }
        }
        out.append("## Functions referencing several anchors\n\n");
        List<Map.Entry<Function, Set<String>>> several = anchorsByFunction.entrySet().stream()
            .filter(e -> e.getValue().size() > 1)
            .sorted((a, b) -> b.getValue().size() - a.getValue().size())
            .toList();
        if (several.isEmpty()) {
            out.append("None.\n");
        }
        for (Map.Entry<Function, Set<String>> e : several) {
            out.append("- `").append(rva(e.getKey().getEntryPoint())).append("` `").append(e.getKey().getName())
               .append("`: ").append(String.join(", ", e.getValue().stream().map(ListStringXrefs::quote).toList()))
               .append('\n');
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

    private static String quote(String text) {
        return "\"" + text + "\"";
    }
}
