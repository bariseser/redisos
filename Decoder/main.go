package main

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"encoding/gob"
	"encoding/json"
	"fmt"
	"google.golang.org/protobuf/encoding/protojson"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protodesc"
	"google.golang.org/protobuf/reflect/protoreflect"
	"google.golang.org/protobuf/types/descriptorpb"
	"google.golang.org/protobuf/types/dynamicpb"
	"io"
	"math"
	"os"
	"runtime/debug"
	"time"
)

type reader struct {
	data   []byte
	budget int
}

func (r *reader) take(n int) []byte {
	if n < 0 || len(r.data) < n {
		panic("Truncated MessagePack")
	}
	b := r.data[:n]
	r.data = r.data[n:]
	return b
}
func (r *reader) number(n int) uint64 {
	var x uint64
	for _, b := range r.take(n) {
		x = x<<8 | uint64(b)
	}
	return x
}
func (r *reader) parse(depth int) any {
	r.budget--
	if depth > 64 || r.budget < 0 {
		panic("MessagePack structure exceeds limits")
	}
	c := r.take(1)[0]
	var count int
	switch {
	case c <= 127:
		return c
	case c >= 224:
		return int8(c)
	case c >= 160 && c <= 191:
		return string(r.take(int(c & 31)))
	case c == 192:
		return nil
	case c == 194 || c == 195:
		return c == 195
	case c >= 196 && c <= 198:
		return r.take(int(r.number(1 << (c - 196))))
	case c == 202:
		return math.Float32frombits(binary.BigEndian.Uint32(r.take(4)))
	case c == 203:
		return math.Float64frombits(r.number(8))
	case c >= 204 && c <= 207:
		return r.number(1 << (c - 204))
	case c >= 208 && c <= 211:
		w := 1 << (c - 208)
		shift := 64 - w*8
		return int64(r.number(w)<<shift) >> shift
	case c >= 217 && c <= 219:
		return string(r.take(int(r.number(1 << (c - 217)))))
	case c >= 128 && c <= 159:
		count = int(c & 15)
	case c >= 220 && c <= 223:
		count = int(r.number(2 << (c & 1)))
	default:
		panic("Unsupported MessagePack extension")
	}
	if count > r.budget {
		panic("Oversized MessagePack collection")
	}
	if c <= 143 || c >= 222 {
		values := map[string]any{}
		for i := 0; i < count; i++ {
			k := fmt.Sprint(r.parse(depth + 1))
			values[k] = r.parse(depth + 1)
		}
		return values
	}
	values := make([]any, count)
	for i := range values {
		values[i] = r.parse(depth + 1)
	}
	return values
}
func decode(mode string, b []byte, args []string) ([]byte, error) {
	switch mode {
	case "Gzip":
		z, e := gzip.NewReader(bytes.NewReader(b))
		if e != nil {
			return nil, e
		}
		defer z.Close()
		return io.ReadAll(io.LimitReader(z, 8388609))
	case "MessagePack":
		r := reader{b, 100000}
		v := r.parse(0)
		if len(r.data) > 0 {
			return nil, fmt.Errorf("Trailing MessagePack data")
		}
		return json.MarshalIndent(v, "", "  ")
	case "Go Gob":
		for _, v := range []any{new(string), new(int64), new(uint64), new(float64), new(bool), new([]string), new([]byte), new(map[string]string), new(map[string]int64), new(map[string]any)} {
			if gob.NewDecoder(bytes.NewReader(b)).Decode(v) == nil {
				return json.MarshalIndent(v, "", "  ")
			}
		}
		return nil, fmt.Errorf("Unsupported Gob type. Use a primitive, string slice, byte slice or string-keyed map.")
	case "Protobuf":
		if len(args) != 2 {
			return nil, fmt.Errorf("Select a FileDescriptorSet and enter a message name")
		}
		file, e := os.Open(args[0])
		if e != nil {
			return nil, e
		}
		defer file.Close()
		data, e := io.ReadAll(io.LimitReader(file, 8388608))
		if e != nil {
			return nil, e
		}
		set := new(descriptorpb.FileDescriptorSet)
		if e = proto.Unmarshal(data, set); e != nil {
			return nil, e
		}
		files, e := protodesc.NewFiles(set)
		if e != nil {
			return nil, e
		}
		desc, e := files.FindDescriptorByName(protoreflect.FullName(args[1]))
		if e != nil {
			return nil, e
		}
		kind, ok := desc.(protoreflect.MessageDescriptor)
		if !ok {
			return nil, fmt.Errorf("Expected a message descriptor")
		}
		msg := dynamicpb.NewMessage(kind)
		if e = proto.Unmarshal(b, msg); e != nil {
			return nil, e
		}
		return protojson.MarshalOptions{Indent: "  "}.Marshal(msg)
	}
	return nil, fmt.Errorf("Unknown format")
}
func main() {
	debug.SetMemoryLimit(64 << 20)
	time.AfterFunc(5*time.Second, func() { os.Exit(2) })
	defer func() {
		if e := recover(); e != nil {
			fmt.Print(e)
			os.Exit(1)
		}
	}()
	data, err := io.ReadAll(io.LimitReader(os.Stdin, 8388609))
	if err != nil || len(data) > 8388608 {
		panic("Input too large")
	}
	out, err := decode(os.Args[1], data, os.Args[2:])
	if err != nil {
		panic(err)
	}
	if len(out) > 8388608 {
		panic("Decoded output exceeds 8 MB")
	}
	os.Stdout.Write(out)
}
