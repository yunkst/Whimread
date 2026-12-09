'use strict';

export {};
// top 100+ 高频口令与项目特有条目(共 112 条;来源:公开泄露库高频榜,全小写;命中比较时口令已 toLowerCase)
const LIST = ['123456', 'password', '123456789', '12345678', '12345', 'qwerty', '1234567890',
    '1234567', '111111', '123123', 'abc123', 'password1', '1234', 'qwerty123', '000000',
    'iloveyou', '1q2w3e4r', 'qwertyuiop', 'monkey', 'dragon', '123321', '654321', '666666',
    '123qwe', 'myspace1', '121212', 'homelesspa', '123abc', 'sunshine', 'princess',
    'letmein', 'football', 'welcome', 'admin', 'admin123', 'root', 'toor', 'pass123',
    'master', 'hello', 'freedom', 'whatever', 'qazwsx', 'trustno1', 'batman', 'superman',
    'michael', 'shadow', 'baseball', 'soccer', 'hockey', 'killer', 'george', 'sexy',
    'andrew', 'charlie', 'jordan', 'jennifer', 'hunter', 'buster', 'thomas', 'tigger',
    'robert', 'soccer1', 'harley', 'ranger', 'daniel', 'starwars', 'klaster', '112233',
    'asdf', 'zxcvbnm', 'asdfgh', 'computer', 'michelle', 'jessica', 'pepper', '1111',
    'zxcvbn', '555555', '11111111', '131313', 'freedom1', '777777', 'pass', 'maggie',
    '159753', 'aaaaaa', 'ginger', 'princess1', 'joshua', 'cheese', 'amanda', 'summer',
    'ashley', 'nicole', 'chelsea', 'biteme', 'matthew', 'access', 'yankees', '987654321',
    'dallas', 'austin', 'thunder', 'taylor', 'matrix', 'mustang', 'whimread', 'whimread123',
    'password123456', 'password123456!!'];
const COMMON_PASSWORDS = new Set(LIST);
export { COMMON_PASSWORDS };
