import ctypes as C, pathlib, sys
x=C.CDLL('libxkbcommon.so.0')
P=C.c_void_p
def bind(name, ret, *args):
    f=getattr(x,name);f.restype=ret;f.argtypes=args;return f
ctx=bind('xkb_context_new',P,C.c_int)(0)
append=bind('xkb_context_include_path_append',C.c_int,P,C.c_char_p)
assert append(ctx,str(pathlib.Path(sys.argv[1]).resolve()).encode())
class N(C.Structure):
    _fields_=[(n,C.c_char_p) for n in ('rules','model','layout','variant','options')]
names=N(b'evdev',b'pc105',b'titan2',b'printed',b'')
km=bind('xkb_keymap_new_from_names',P,P,C.POINTER(N),C.c_int)(ctx,C.byref(names),0)
assert km, 'XKB keymap failed'
state_new=bind('xkb_state_new',P,P)
update=bind('xkb_state_update_key',C.c_int,P,C.c_uint32,C.c_int)
get=bind('xkb_state_key_get_utf8',C.c_int,P,C.c_uint32,C.c_char_p,C.c_size_t)
unref=bind('xkb_state_unref',None,P)
def read(code,mod=None):
    s=state_new(km); assert s
    if mod: update(s,mod+8,1)
    buf=C.create_string_buffer(32)
    get(s,code+8,buf,len(buf))
    result=buf.value.decode()
    unref(s)
    return result
rows=[(16,'qwertyuiop','`~!@#$%^&*'),(30,'asdfghjkl','\\|/-_=+[]'),(44,'zxcvbnm','<>(){};')]
# printed Alt known by the physical device keymap
alts=['0123()-_/:','@456*#+"\'','!789.,?']
for start,letters,symbols in rows:
    print(letters,''.join(read(start+i,100) for i in range(len(letters))), 'Alt:', ''.join(read(start+i,56) for i in range(len(letters))))
    assert ''.join(read(start+i) for i in range(len(letters)))==letters
    assert ''.join(read(start+i,42) for i in range(len(letters)))==letters.upper()
    assert ''.join(read(start+i,100) for i in range(len(letters)))==symbols
for (start,letters,_),expected in zip(rows,alts):
    assert ''.join(read(start+i,56) for i in range(len(letters)))==expected
assert read(57,100)=='\t'
print('PASS: real libxkbcommon compiled Titan 2 map and verified base, Shift, printed Alt, all 26 Sym chords and Sym+Space')
