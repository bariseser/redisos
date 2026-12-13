package main

import (
	"bytes"
	"compress/gzip"
	"encoding/gob"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/descriptorpb"
	"os"
	"testing"
)

func TestFormats(t *testing.T) {
	var b bytes.Buffer
	z := gzip.NewWriter(&b)
	z.Write([]byte("test"))
	z.Close()
	if out, e := decode("Gzip", b.Bytes(), nil); e != nil || string(out) != "test" {
		t.Fatal(e)
	}
	b.Reset()
	gob.NewEncoder(&b).Encode(map[string]string{"a": "test"})
	if out, e := decode("Go Gob", b.Bytes(), nil); e != nil || !bytes.Contains(out, []byte("test")) {
		t.Fatal(e)
	}
	if out, e := decode("MessagePack", []byte{0x81, 0xa1, 'x', 42}, nil); e != nil || !bytes.Contains(out, []byte("42")) {
		t.Fatal(e)
	}
	field := &descriptorpb.FieldDescriptorProto{Name: proto.String("id"), Number: proto.Int32(1), Type: descriptorpb.FieldDescriptorProto_TYPE_INT32.Enum(), Label: descriptorpb.FieldDescriptorProto_LABEL_OPTIONAL.Enum()}
	message := &descriptorpb.DescriptorProto{Name: proto.String("Sample"), Field: []*descriptorpb.FieldDescriptorProto{field}}
	set := &descriptorpb.FileDescriptorSet{File: []*descriptorpb.FileDescriptorProto{{Name: proto.String("sample.proto"), Syntax: proto.String("proto3"), MessageType: []*descriptorpb.DescriptorProto{message}}}}
	raw, _ := proto.Marshal(set)
	path := t.TempDir() + "/schema.pb"
	os.WriteFile(path, raw, 0600)
	if out, e := decode("Protobuf", []byte{8, 42}, []string{path, "Sample"}); e != nil || !bytes.Contains(out, []byte("42")) {
		t.Fatal(e)
	}
}
