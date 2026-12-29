"""Makes the model that finds a person small enough for an APK.

    python person.py model.onnx ../../assets/models/person.onnx

model.onnx is MODNet (Apache 2.0, https://github.com/ZHKKKe/MODNet), as ONNX from
https://huggingface.co/Xenova/modnet. Its weights become 8-bit numbers with a scale
for each channel, 26 -> 6.7 MB, and it still calculates exactly. The version there
that is 8-bit everywhere is as small, but leaves holes in people. Needs onnx, NumPy.
"""
import sys

import numpy as np
import onnx
from onnx import helper, numpy_helper

model = onnx.load(sys.argv[1])
if model.opset_import[0].version < 13:
    model = onnx.version_converter.convert_version(model, 13)
graph, uses = model.graph, {}
for node in graph.node:
    for name in node.input:
        uses.setdefault(name, set()).add(node.op_type)

packed, unpack = [], []
for tensor in list(graph.initializer):
    a = numpy_helper.to_array(tensor)
    if a.dtype != np.float32 or a.size <= 2000 or a.ndim < 2 or not uses.get(tensor.name, set()) <= {'Conv', 'ConvTranspose', 'Gemm', 'MatMul'}:
        continue
    scale = np.maximum(np.abs(a.reshape(len(a), -1)).max(1), 1e-9) / 127
    small = np.clip(np.round(a / scale.reshape(-1, *[1] * (a.ndim - 1))), -127, 127).astype(np.int8)
    names = [tensor.name + end for end in ('_q', '_s', '_z')]
    graph.initializer.remove(tensor)
    packed += [numpy_helper.from_array(v, n) for v, n in zip((small, scale.astype(np.float32), np.zeros(len(a), np.int8)), names)]
    unpack.append(helper.make_node('DequantizeLinear', names, [tensor.name], axis=0))
graph.initializer.extend(packed)
nodes = list(graph.node)
del graph.node[:]
graph.node.extend(unpack + nodes)
onnx.checker.check_model(model)
onnx.save(model, sys.argv[2])
