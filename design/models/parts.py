"""Turns the model that tells hair, skin and clothes apart into ONNX.

    python parts.py selfie_multiclass_256x256.tflite ../../assets/models/parts.onnx

The file is Google's (Apache 2.0), from
https://ai.google.dev/edge/mediapipe/solutions/vision/image_segmenter
Its weights become 8-bit numbers with a scale for each channel, 16 -> 4.3 MB. That
gives another answer for 0.1 to 0.4% of the places in a photo; without it, "full" as
the third word, there is no difference. Needs onnx, tflite and NumPy.
"""
import sys,tflite,numpy as np,onnx
MODE=(sys.argv+['small'])[3]
from onnx import helper as H,numpy_helper as nh,TensorProto as T
buf=open(sys.argv[1],'rb').read(); m=tflite.Model.GetRootAs(buf,0); g=m.Subgraphs(0)
name={v:k for k,v in vars(tflite.BuiltinOperator).items() if isinstance(v,int)}
def tn(i): return 't%d'%i
def shape(i): return [int(v) for v in g.Tensors(i).ShapeAsNumpy()] if g.Tensors(i).ShapeLength() else []
DT={0:np.float32,1:np.float16,2:np.int32,4:np.int64,9:np.int8}
def const(i):
    t=g.Tensors(i); b=m.Buffers(t.Buffer())
    if b.DataLength()==0: return None
    return np.frombuffer(b.DataAsNumpy().tobytes(),DT[t.Type()]).reshape(shape(i))
nodes=[];inits=[];have=set();nhwc={}
def init(n,a): 
    if n not in have: have.add(n); inits.append(nh.from_array(a,n))
    return n
k=0
def new(p='x'):
    global k; k+=1; return f'{p}{k}'
def node(op,i,o=None,**a):
    o=o or new(); nodes.append(H.make_node(op,i,[o],**a)); return o
def val(i):
    c=const(i)
    if c is not None: return init(tn(i),c.astype(np.float32) if c.dtype==np.float16 else c)
    return nhwc.get(i,tn(i))
W8=set()
def weight(n,a,axis):
    ax=[d for d in range(a.ndim) if d!=axis]; s=np.maximum(np.abs(a).max(tuple(ax)),1e-9)/127; sh=[1]*a.ndim; sh[axis]=-1
    if MODE=='full' or a.size<=1500: return init(n+'_f',a)
    q=np.clip(np.round(a/s.reshape(sh)),-127,127).astype(np.int8); init(n+'_q',q); init(n+'_s',s.astype(np.float32)); init(n+'_z',np.zeros(len(s),np.int8))
    return node('DequantizeLinear',[n+'_q',n+'_s',n+'_z'],axis=axis)
def act(x,f,o):
    if f==0: nodes.append(H.make_node('Identity',[x],[o]))
    elif f==1: nodes.append(H.make_node('Relu',[x],[o]))
    elif f==3: nodes.append(H.make_node('Clip',[x,init('zero',np.float32(0)),init('six',np.float32(6))],[o]))
    else: raise Exception(f'act {f}')
def opt(op,cls): o=cls(); t=op.BuiltinOptions(); o.Init(t.Bytes,t.Pos); return o
def pads(size,kern,stride,dil,same):
    if not same: return 0,0
    e=(kern-1)*dil+1; o=-(-size//stride); p=max(0,(o-1)*stride+e-size); return p//2,p-p//2
ops={}
for j in range(g.OperatorsLength()):
    op=g.Operators(j); c=m.OperatorCodes(op.OpcodeIndex()); code=max(c.BuiltinCode(),c.DeprecatedBuiltinCode()); n=name[code]; ops[n]=ops.get(n,0)+1
    I=[int(v) for v in op.InputsAsNumpy()]; O=int(op.Outputs(0)); out=tn(O)
    if n in('CONV_2D','DEPTHWISE_CONV_2D'):
        d=n[0]=='D'; o=opt(op,tflite.DepthwiseConv2DOptions if d else tflite.Conv2DOptions); w=const(I[1]); w=w.astype(np.float32); h_,w_=shape(I[0])[1:3]; same=o.Padding()==0
        w=w.transpose(3,0,1,2) if d else w.transpose(0,3,1,2) # NCHW: depthwise 1,h,w,c -> c,1,h,w
        a,b=pads(h_,w.shape[2],o.StrideH(),o.DilationHFactor(),same); c_,e=pads(w_,w.shape[3],o.StrideW(),o.DilationWFactor(),same)
        x=node('Transpose',[val(I[0])],perm=[0,3,1,2]); inp=[x,weight(tn(I[1]),w,0)]
        if len(I)>2 and I[2]>=0: inp.append(init(tn(I[2])+'b',const(I[2]).astype(np.float32)))
        y=node('Conv',inp,strides=[o.StrideH(),o.StrideW()],dilations=[o.DilationHFactor(),o.DilationWFactor()],pads=[a,c_,b,e],group=w.shape[0] if d else 1)
        act(node('Transpose',[y],perm=[0,2,3,1]),o.FusedActivationFunction(),out)
    elif n=='TRANSPOSE_CONV':
        o=opt(op,tflite.TransposeConvOptions); w=const(I[1]).astype(np.float32).transpose(3,0,1,2); os=shape(O); hs,ws=shape(I[2])[1:3]
        p=[max(0,(hs-1)*o.StrideH()+w.shape[2]-os[1]),max(0,(ws-1)*o.StrideW()+w.shape[3]-os[2])] if o.Padding()==0 else [0,0]
        inp=[node('Transpose',[val(I[2])],perm=[0,3,1,2]),weight(tn(I[1]),w,1)]
        if len(I)>3 and I[3]>=0: inp.append(init(tn(I[3])+'b',const(I[3]).astype(np.float32)))
        y=node('ConvTranspose',inp,strides=[o.StrideH(),o.StrideW()],pads=[p[0]//2,p[1]//2,p[0]-p[0]//2,p[1]-p[1]//2]); nodes.append(H.make_node('Transpose',[y],[out],perm=[0,2,3,1]))
    elif n in('ADD','MUL'): act(node(n.capitalize(),[val(I[0]),val(I[1])]),opt(op,tflite.AddOptions if n=='ADD' else tflite.MulOptions).FusedActivationFunction(),out)
    elif n=='RESHAPE': nodes.append(H.make_node('Reshape',[val(I[0]),init(out+'s',np.array(shape(O),np.int64))],[out]))
    elif n=='TRANSPOSE': nodes.append(H.make_node('Transpose',[val(I[0])],[out],perm=[int(v) for v in const(I[1])]))
    elif n=='SOFTMAX': o=opt(op,tflite.SoftmaxOptions); assert o.Beta()==1; nodes.append(H.make_node('Softmax',[val(I[0])],[out],axis=-1))
    elif n=='SUM': nodes.append(H.make_node('ReduceSum',[val(I[0]),init(out+'a',np.atleast_1d(const(I[1])).astype(np.int64))],[out],keepdims=int(opt(op,tflite.ReducerOptions).KeepDims())))
    elif n in('RESIZE_BILINEAR','RESIZE_NEAREST_NEIGHBOR'):
        b=n=='RESIZE_BILINEAR'; o=opt(op,tflite.ResizeBilinearOptions if b else tflite.ResizeNearestNeighborOptions); s=shape(O); x=node('Transpose',[val(I[0])],perm=[0,3,1,2])
        mode='asymmetric' if not b else 'align_corners' if o.AlignCorners() else 'half_pixel' if o.HalfPixelCenters() else 'asymmetric'
        y=node('Resize',[x,'','',init(out+'z',np.array([s[0],s[3],s[1],s[2]],np.int64))],mode='linear' if b else 'nearest',coordinate_transformation_mode=mode,**({} if b else dict(nearest_mode='floor'))); nodes.append(H.make_node('Transpose',[y],[out],perm=[0,2,3,1]))
    elif n=='DEQUANTIZE': init(out,const(I[0]).astype(np.float32)); 
    elif n=='HARD_SWISH': nodes.append(H.make_node('HardSwish',[val(I[0])],[out]))
    elif n=='LOGISTIC': nodes.append(H.make_node('Sigmoid',[val(I[0])],[out]))
    elif n=='RELU': nodes.append(H.make_node('Relu',[val(I[0])],[out]))
    elif n=='CONCATENATION': nodes.append(H.make_node('Concat',[val(i) for i in I],[out],axis=opt(op,tflite.ConcatenationOptions).Axis()))
    elif n=='AVERAGE_POOL_2D' or n=='MEAN': raise Exception(n)
    else: raise Exception(n)
print(ops); i0,o0=int(g.InputsAsNumpy()[0]),int(g.OutputsAsNumpy()[0])
gr=H.make_graph(nodes,'people',[H.make_tensor_value_info(tn(i0),T.FLOAT,shape(i0))],[H.make_tensor_value_info(tn(o0),T.FLOAT,shape(o0))],inits)
mm=H.make_model(gr,opset_imports=[H.make_opsetid('',14)]); mm.ir_version=8; onnx.checker.check_model(mm); onnx.save(mm,sys.argv[2])
used={x for n in nodes for x in n.input}
assert all(i.name in used for i in inits)
